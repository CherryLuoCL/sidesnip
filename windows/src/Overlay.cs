using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Windows.Forms;

namespace Sidesnip
{
    enum Outcome { Cancel, Copy, Save, Long }

    /// <summary>
    /// Full-desktop window that shows the frozen screen and lets the user pick a region and mark it up.
    /// Coordinates inside this class are client pixels (screen pixels minus the virtual-screen origin).
    /// </summary>
    sealed class Overlay : Form
    {
        internal enum Mode { Pick, Drag, Ready, Move, Resize, Draw, Shift, Stretch }

        sealed class Btn { public string Id, Tip; public Rectangle R; public int Arg; }

        readonly Rectangle vs;
        readonly Surface orig, dim, canvas;
        Surface mosaic; TextureBrush mosaicBrush;
        readonly List<WinNode> wins;
        readonly List<Rectangle> monitors = new List<Rectangle>();   // client coordinates

        internal Mode mode = Mode.Pick;
        internal Rectangle sel, hover;
        Point cur, down;
        Rectangle downSel;
        int edges;                      // bit mask: 1 left, 2 right, 4 top, 8 bottom
        internal Tool tool = Tool.None;
        internal int size = 0, color = 0;
        readonly List<int> seps = new List<int>();   // x of the separator lines in the toolbar
        Mark held;                                   // placed mark that is being dragged, as it was before
        int heldAt, sides;                           // its place in the list; the sides that are being pulled
        internal Mark shown;                         // the shape whose handles are visible
        internal int Hot { get { return hot == null ? -1 : btns.IndexOf(hot); } }
        internal readonly List<Mark> marks = new List<Mark>();
        // Undo keeps the whole list of marks before each change, so it also takes back moving and stretching.
        readonly List<Mark[]> past = new List<Mark[]>(), future = new List<Mark[]>();
        Mark live;
        TextBox box; Point boxAt;
        readonly List<Btn> btns = new List<Btn>();
        Rectangle bar, sub;
        Btn hot;
        float S = 1;
        string toast;
        bool done;

        // Editing a finished long screenshot: the picture is taller than the screen and scrolls inside "port".
        readonly bool doc; readonly Rectangle port;
        internal int scroll;
        Point Org { get { return doc ? new Point(port.X, port.Y - scroll) : Point.Empty; } }   // where picture pixel (0,0) is on screen
        Point ToPic(Point p) { return new Point(p.X - Org.X, p.Y - Org.Y); }
        internal bool Busy;             // a dialog is open on top

        /// <summary>Result, cropped image (null for Cancel/Long) and the selection in screen coordinates.</summary>
        public Action<Outcome, Bitmap, Rectangle> Done;

        public Overlay(Surface shot, Rectangle virtualScreen, List<WinNode> windows, IEnumerable<Rectangle> screens,
            Bitmap longImage = null, Rectangle longRegion = default(Rectangle))
        {
            vs = virtualScreen; wins = windows;
            doc = longImage != null;
            foreach (Rectangle r in screens) monitors.Add(new Rectangle(r.X - vs.X, r.Y - vs.Y, r.Width, r.Height));
            if (doc)
            {
                dim = shot;
                orig = new Surface(longImage.Width, longImage.Height);
                using (Graphics g = Graphics.FromImage(orig.Bmp)) g.DrawImage(longImage, new Rectangle(0, 0, orig.W, orig.H), new Rectangle(0, 0, orig.W, orig.H), GraphicsUnit.Pixel);
                port = new Rectangle(longRegion.X - vs.X, longRegion.Y - vs.Y, longRegion.Width, Math.Min(longRegion.Height, orig.H));
            }
            else { orig = shot; dim = new Surface(orig.W, orig.H); dim.CopyFrom(orig); }
            canvas = new Surface(orig.W, orig.H); canvas.CopyFrom(orig);
            using (Graphics g = Graphics.FromImage(dim.Bmp))
            using (var b = new SolidBrush(Color.FromArgb(140, 0, 0, 0))) g.FillRectangle(b, 0, 0, dim.W, dim.H);

            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.Opaque, true);
            AutoScaleMode = AutoScaleMode.None;
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false; TopMost = true; KeyPreview = true;
            StartPosition = FormStartPosition.Manual;
            Bounds = vs;
            Cursor = Cursors.Cross;
            Text = "Sidesnip 截图";
            cur = new Point(Cursor.Position.X - vs.X, Cursor.Position.Y - vs.Y);
            if (doc) { sel = port; mode = Mode.Ready; Cursor = Cursors.Default; Relayout(); } else UpdateHover();
        }

        void ScrollTo(int y)
        {
            y = Math.Max(0, Math.Min(orig.H - port.Height, y));
            if (!doc || y == scroll || mode != Mode.Ready) return;
            CommitText();
            scroll = y; Invalidate();
        }

        protected override void OnMouseWheel(MouseEventArgs e) { ScrollTo(scroll - e.Delta); }

        protected override CreateParams CreateParams
        {
            get { CreateParams p = base.CreateParams; p.ExStyle |= 0x80; return p; }
        }

        // ---------- geometry helpers ----------

        Rectangle MonitorAt(Point p)
        {
            foreach (Rectangle m in monitors) if (m.Contains(p)) return m;
            return monitors[0];
        }

        static Rectangle FromPoints(Point a, Point b)
        {
            return new Rectangle(Math.Min(a.X, b.X), Math.Min(a.Y, b.Y), Math.Abs(a.X - b.X) + 1, Math.Abs(a.Y - b.Y) + 1);
        }

        Rectangle Clip(Rectangle r) { return Rectangle.Intersect(r, new Rectangle(0, 0, dim.W, dim.H)); }

        void UpdateHover()
        {
            Rectangle m = MonitorAt(cur);
            m.Offset(vs.Location);
            Rectangle r = WindowFinder.At(wins, new Point(cur.X + vs.X, cur.Y + vs.Y), m);
            r.Offset(-vs.X, -vs.Y);
            hover = Clip(r);
            if (hover.IsEmpty) hover = MonitorAt(cur);
        }

        int HitEdges(Point p)
        {
            int t = (int)(7 * S), m = 0;
            if (!Rectangle.Inflate(sel, t, t).Contains(p)) return 0;
            if (Math.Abs(p.X - sel.Left) <= t) m |= 1; else if (Math.Abs(p.X - sel.Right) <= t) m |= 2;
            if (Math.Abs(p.Y - sel.Top) <= t) m |= 4; else if (Math.Abs(p.Y - sel.Bottom) <= t) m |= 8;
            return m;
        }

        // ---------- toolbar ----------

        void Relayout()
        {
            btns.Clear();
            bar = sub = Rectangle.Empty;
            if (mode != Mode.Ready && mode != Mode.Draw && mode != Mode.Shift && mode != Mode.Stretch) return;
            Rectangle mon = MonitorAt(new Point(Math.Min(sel.Right, dim.W) - 1, Math.Min(sel.Bottom, dim.H) - 1));
            S = Native.ScaleAt(new Point(mon.X + vs.X + mon.Width / 2, mon.Y + vs.Y + mon.Height / 2));

            string[,] defs =
            {
                { "rect", "矩形" }, { "ellipse", "椭圆" }, { "arrow", "箭头" }, { "pen", "画笔" },
                { "mosaic", "马赛克" }, { "text", "文字" }, { "|", "" },
                { "long", "长截图" }, { "undo", "撤销 Ctrl+Z" }, { "save", "保存 Ctrl+S" }, { "|", "" },
                { "cancel", "取消 Esc" }, { "ok", "完成 Enter" }
            };
            // Sizes as in WeChat: 48 high, a button every 48, separators 17 wide.
            int b = (int)(48 * S), pad = (int)(4 * S), sep = (int)(17 * S), gap = (int)(15 * S), h = b;
            int w = 2 * pad;
            for (int i = 0; i < defs.GetLength(0); i++) if (!doc || defs[i, 0] != "long") w += defs[i, 0] == "|" ? sep : b;

            // Second panel: sizes and colours.
            int c = (int)(32 * S);
            bool colors = tool != Tool.Mosaic;
            int sw = 2 * pad + 3 * c + (colors ? sep + Theme.Palette.Length * c : 0), sh = c + 2 * pad;

            bool twoRows = tool != Tool.None;
            int need = h + gap + (twoRows ? sh + 2 * pad : 0);
            int y; bool below = true;
            if (sel.Bottom + need <= mon.Bottom) y = sel.Bottom + gap;
            else if (sel.Top - need >= mon.Top) { y = sel.Top - gap - h; below = false; }
            else { y = Math.Min(sel.Bottom, mon.Bottom) - gap - h; below = false; }
            int x = Math.Max(mon.Left + pad, Math.Min(sel.Right, mon.Right - pad) - w);
            bar = new Rectangle(x, y, w, h);
            seps.Clear();
            int cx = x + pad;
            for (int i = 0; i < defs.GetLength(0); i++)
            {
                if (doc && defs[i, 0] == "long") continue;
                if (defs[i, 0] == "|") { seps.Add(cx + sep / 2); cx += sep; continue; }
                btns.Add(new Btn { Id = defs[i, 0], Tip = defs[i, 1], R = new Rectangle(cx, y, b, b) });
                cx += b;
            }
            if (!twoRows) return;
            sub = new Rectangle(x, below ? bar.Bottom + 2 * pad : bar.Top - 2 * pad - sh, sw, sh);
            int left = sub.X + pad, top = sub.Y + pad;
            for (int i = 0; i < 3; i++) btns.Add(new Btn { Id = "size", Arg = i, Tip = "", R = new Rectangle(left + i * c, top, c, c) });
            if (colors)
                for (int i = 0; i < Theme.Palette.Length; i++)
                    btns.Add(new Btn { Id = "color", Arg = i, Tip = "", R = new Rectangle(left + 3 * c + sep + i * c, top, c, c) });
        }

        Btn BtnAt(Point p)
        {
            foreach (Btn b in btns) if (b.R.Contains(p)) return b;
            return null;
        }

        /// <summary>Centre of a toolbar button; used by the tests to click like a user.</summary>
        internal Point ButtonCenter(string id, int arg)
        {
            foreach (Btn b in btns)
                if (b.Id == id && b.Arg == arg) return new Point(b.R.X + b.R.Width / 2, b.R.Y + b.R.Height / 2);
            throw new ArgumentException(id);
        }

        void Press(Btn b)
        {
            switch (b.Id)
            {
                case "rect": Pick(Tool.Rect); break;
                case "ellipse": Pick(Tool.Ellipse); break;
                case "arrow": Pick(Tool.Arrow); break;
                case "pen": Pick(Tool.Pen); break;
                case "mosaic": Pick(Tool.Mosaic); break;
                case "text": Pick(Tool.Text); break;
                case "undo": Undo(); break;
                case "size": size = b.Arg; StyleBox(); break;
                case "color": color = b.Arg; StyleBox(); break;
                case "long": End(Outcome.Long); break;
                case "save": End(Outcome.Save); break;
                case "cancel": End(Outcome.Cancel); break;
                case "ok": End(Outcome.Copy); break;
            }
        }

        void Pick(Tool t)
        {
            CommitText();
            tool = tool == t ? Tool.None : t;
            Relayout();
        }

        // ---------- annotations ----------

        Brush MosaicBrush()
        {
            if (mosaicBrush == null)
            {
                mosaic = orig.Pixelate(Math.Max(6, (int)(12 * S)));
                mosaicBrush = new TextureBrush(mosaic.Bmp, WrapMode.Clamp);
            }
            return mosaicBrush;
        }

        void DrawMark(Graphics g, Mark m) { m.Draw(g, m.Tool == Tool.Mosaic ? MosaicBrush() : null); }

        void AddMark(Mark m)
        {
            Remember(); marks.Add(m);
            using (Graphics g = Graphics.FromHdc(canvas.Hdc)) DrawMark(g, m);
        }

        void Rebuild()
        {
            canvas.CopyFrom(orig);
            using (Graphics g = Graphics.FromHdc(canvas.Hdc)) foreach (Mark m in marks) DrawMark(g, m);
            Invalidate();
        }

        void Remember() { past.Add(marks.ToArray()); future.Clear(); }

        void Undo()
        {
            if (box != null) DropBox(); else Travel(past, future);
        }

        void Travel(List<Mark[]> from, List<Mark[]> to)
        {
            if (from.Count == 0) return;
            to.Add(marks.ToArray());
            marks.Clear(); marks.AddRange(from[from.Count - 1]); from.RemoveAt(from.Count - 1);
            shown = null;
            Rebuild();
        }

        /// <summary>The topmost shape under the pointer that can be stretched there, and which of its sides.</summary>
        int Grab(Point p, out int index)
        {
            Point q = ToPic(p);
            for (index = marks.Count - 1; index >= 0; index--)
            {
                int s = marks[index].Stretchy ? marks[index].Sides(q, marks[index] == shown) : 0;
                if (s != 0) return s;
            }
            return 0;
        }

        /// <summary>Handles appear when the pointer touches a shape and stay while it is within the shape's frame.</summary>
        void UpdateShown(Point p)
        {
            int i;
            if (!sel.Contains(p) || bar.Contains(p) || sub.Contains(p)) { shown = null; return; }
            if (Grab(p, out i) != 0) { shown = marks[i]; return; }
            if (shown != null && !Rectangle.Inflate(shown.Box(), (int)(12 * S), (int)(12 * S)).Contains(ToPic(p))) shown = null;
        }

        Mark NewMark(Point p)
        {
            var m = new Mark { Tool = tool, Color = Theme.Palette[color], Size = size, Scale = S };
            m.P.Add(ToPic(p));
            return m;
        }

        void OpenBox(Point p)
        {
            boxAt = p;
            box = new TextBox { Multiline = true, BorderStyle = BorderStyle.None, WordWrap = false, Location = p, AcceptsReturn = true };
            StyleBox();
            box.TextChanged += delegate { FitBox(); };
            Controls.Add(box);
            box.Focus();
        }

        void StyleBox()
        {
            if (box == null) return;
            Font old = box.Font;
            box.Font = Mark.MakeFont(size, S);
            if (old != null && old != Font) old.Dispose();
            box.ForeColor = Theme.Palette[color];
            box.BackColor = box.ForeColor.GetBrightness() > 0.8f ? Color.FromArgb(70, 70, 70) : Color.White;
            FitBox();
        }

        void FitBox()
        {
            Size s = TextRenderer.MeasureText(box.Text + "国", box.Font, Size.Empty, Mark.TextFlags);
            box.Size = new Size(s.Width + (int)(12 * S), s.Height + 2);
            box.SelectionStart = box.SelectionStart;
        }

        internal void TypeForTest(string s) { box.Text = s; }

        void DropBox()
        {
            if (box == null) return;
            TextBox b = box; box = null;
            Controls.Remove(b);
            b.Font.Dispose(); b.Dispose();
            Focus(); Invalidate();
        }

        void CommitText()
        {
            if (box == null) return;
            string t = box.Text.TrimEnd();
            if (t.Length > 0)
            {
                Mark m = NewMark(boxAt);
                m.Tool = Tool.Text; m.Text = t;
                AddMark(m);
            }
            DropBox();
        }

        // ---------- input ----------

        protected override void OnMouseDown(MouseEventArgs e) { Down(e.Location, e.Button, e.Clicks); }
        protected override void OnMouseMove(MouseEventArgs e) { MoveTo(e.Location); }
        protected override void OnMouseUp(MouseEventArgs e) { if (e.Button == MouseButtons.Left) Up(e.Location); }

        internal void Down(Point p, MouseButtons button, int clicks)
        {
            cur = p; toast = null;
            if (button == MouseButtons.Right)
            {
                if (doc) return;                             // too easy a way to lose a long capture
                if (mode == Mode.Pick || mode == Mode.Drag) End(Outcome.Cancel);
                else Restart();
                return;
            }
            if (button != MouseButtons.Left) return;
            down = p;
            if (mode == Mode.Pick) { mode = Mode.Drag; sel = Rectangle.Empty; Invalidate(); return; }
            if (mode != Mode.Ready) return;

            Btn b = BtnAt(p);
            if (b != null) { Press(b); if (!done) Invalidate(); return; }
            if (bar.Contains(p) || sub.Contains(p)) return;
            if (box != null) { CommitText(); return; }

            bool inside = sel.Contains(p);
            if (tool != Tool.None)
            {
                if (!inside) return;
                if (StartStretch(p)) return;
                for (int i = marks.Count - 1; i >= 0; i--)          // drag a text that was already placed
                    if (marks[i].Grip().Contains(ToPic(p)))
                    {
                        held = marks[i]; heldAt = i; mode = Mode.Shift; Invalidate();
                        return;
                    }
                if (tool == Tool.Text) { OpenBox(p); return; }
                live = NewMark(p); mode = Mode.Draw; Invalidate();
                return;
            }
            if (inside && clicks == 2) { End(Outcome.Copy); return; }
            if (inside && (doc || HitEdges(p) == 0) && StartStretch(p)) return;
            if (doc) return;
            edges = HitEdges(p); downSel = sel;
            if (edges != 0) mode = Mode.Resize;
            else if (inside) mode = Mode.Move;
            else if (marks.Count == 0) { mode = Mode.Drag; sel = Rectangle.Empty; }
            else return;
            Relayout(); Invalidate();
        }

        bool StartStretch(Point p)
        {
            int i;
            sides = Grab(p, out i);
            if (sides == 0) return false;
            held = shown = marks[i]; heldAt = i; mode = Mode.Stretch; Invalidate();
            return true;
        }

        /// <summary>Puts a changed copy in place of the mark being dragged; the first change goes into the undo list.</summary>
        void Replace(Mark m)
        {
            if (marks[heldAt] == held) Remember();
            marks[heldAt] = m;
            Rebuild();
        }

        internal void MoveTo(Point p)
        {
            cur = p;
            switch (mode)
            {
                case Mode.Pick: UpdateHover(); break;
                case Mode.Drag:
                    if (!sel.IsEmpty || Math.Abs(p.X - down.X) > 4 || Math.Abs(p.Y - down.Y) > 4) sel = Clip(FromPoints(down, p));
                    break;
                case Mode.Move:
                    sel = new Rectangle(
                        Math.Max(0, Math.Min(dim.W - downSel.Width, downSel.X + p.X - down.X)),
                        Math.Max(0, Math.Min(dim.H - downSel.Height, downSel.Y + p.Y - down.Y)), downSel.Width, downSel.Height);
                    break;
                case Mode.Resize:
                    int l = downSel.Left, t = downSel.Top, r = downSel.Right, b = downSel.Bottom;
                    if ((edges & 1) != 0) l += p.X - down.X;
                    if ((edges & 2) != 0) r += p.X - down.X;
                    if ((edges & 4) != 0) t += p.Y - down.Y;
                    if ((edges & 8) != 0) b += p.Y - down.Y;
                    sel = Clip(Rectangle.FromLTRB(Math.Min(l, r), Math.Min(t, b), Math.Max(Math.Max(l, r), Math.Min(l, r) + 1), Math.Max(Math.Max(t, b), Math.Min(t, b) + 1)));
                    break;
                case Mode.Draw:
                    if (live.Tool == Tool.Pen || live.Tool == Tool.Mosaic) live.P.Add(ToPic(p));
                    else
                    {
                        if ((ModifierKeys & Keys.Shift) != 0 && live.Tool != Tool.Arrow)   // square / circle
                        {
                            int d = Math.Max(Math.Abs(p.X - down.X), Math.Abs(p.Y - down.Y));
                            p = new Point(down.X + (p.X < down.X ? -d : d), down.Y + (p.Y < down.Y ? -d : d));
                        }
                        p = ToPic(p);
                        if (live.P.Count == 1) live.P.Add(p); else live.P[1] = p;
                    }
                    break;
                case Mode.Shift:
                    Mark moved = held.Clone();
                    moved.P[0] = new Point(held.P[0].X + p.X - down.X, held.P[0].Y + p.Y - down.Y);
                    Replace(moved);
                    break;
                case Mode.Stretch:
                    if (p == down && marks[heldAt] == held) return;
                    Replace(shown = held.Stretched(sides, p.X - down.X, p.Y - down.Y));
                    break;
                case Mode.Ready:
                    Btn h = BtnAt(p);
                    Mark was = shown;
                    UpdateShown(p);
                    SetCursor(p, h != null);
                    if (h == hot && was == shown) return;      // nothing visible changed
                    hot = h;
                    break;
            }
            Invalidate();
        }

        static Cursor Arrows(int m)
        {
            return m == 5 || m == 10 ? Cursors.SizeNWSE : m == 6 || m == 9 ? Cursors.SizeNESW : (m & 3) != 0 ? Cursors.SizeWE : Cursors.SizeNS;
        }

        void SetCursor(Point p, bool onBtn)
        {
            Cursor c; int i, pull;
            if (onBtn) c = Cursors.Hand;
            else if (bar.Contains(p) || sub.Contains(p)) c = Cursors.Default;
            else if (sel.Contains(p) && (doc || tool != Tool.None || HitEdges(p) == 0) && (pull = Grab(p, out i)) != 0) c = pull >= 16 ? Cursors.SizeAll : Arrows(pull);
            else if (tool != Tool.None) c = !sel.Contains(p) ? Cursors.Default : tool == Tool.Text ? Cursors.IBeam : Cursors.Cross;
            else if (doc) c = Cursors.Default;
            else
            {
                int m = HitEdges(p);
                c = m != 0 ? Arrows(m) : sel.Contains(p) ? Cursors.SizeAll : Cursors.Cross;
            }
            if (Cursor != c) Cursor = c;
        }

        internal void Up(Point p)
        {
            switch (mode)
            {
                case Mode.Drag:
                    if (sel.IsEmpty) { cur = p; UpdateHover(); sel = hover; }   // plain click: take the suggested window
                    mode = Mode.Ready; break;
                case Mode.Move:
                case Mode.Resize: mode = Mode.Ready; break;
                case Mode.Shift:
                case Mode.Stretch: held = null; mode = Mode.Ready; break;
                case Mode.Draw:
                    mode = Mode.Ready;
                    if (live.Worth()) { AddMark(live); if (live.Stretchy) shown = live; }
                    live = null; break;
                default: return;
            }
            hot = null;
            Relayout(); SetCursor(p, false); Invalidate();
        }

        void Restart()
        {
            DropBox();
            marks.Clear(); past.Clear(); future.Clear(); shown = null; live = null; tool = Tool.None;
            canvas.CopyFrom(orig);
            mode = Mode.Pick; sel = Rectangle.Empty; hot = null;
            Relayout(); UpdateHover(); Cursor = Cursors.Cross; Invalidate();
        }

        /// <summary>Side button while the overlay is up: finish if a region is chosen, otherwise leave.</summary>
        public void SideButton()
        {
            if (Busy) return;
            if (mode == Mode.Ready) End(Outcome.Copy);
            else if (mode == Mode.Pick) End(Outcome.Cancel);
        }

        protected override bool ProcessCmdKey(ref Message msg, Keys k)
        {
            if (box != null)
            {
                if (k == Keys.Escape) { DropBox(); return true; }
                if (k == (Keys.Control | Keys.Enter)) { CommitText(); return true; }
                return base.ProcessCmdKey(ref msg, k);
            }
            return HandleKey(k) || base.ProcessCmdKey(ref msg, k);
        }

        internal bool HandleKey(Keys k)
        {
            bool ready = mode == Mode.Ready;
            switch (k)
            {
                case Keys.Escape: End(Outcome.Cancel); return true;
                case Keys.Enter:
                case Keys.Control | Keys.C: if (ready) End(Outcome.Copy); return true;
                case Keys.Control | Keys.S: if (ready) End(Outcome.Save); return true;
                case Keys.Control | Keys.Z: if (ready) Undo(); return true;
                case Keys.Control | Keys.Y: if (ready) Travel(future, past); return true;
                case Keys.Control | Keys.A:
                    if (!doc && (mode == Mode.Pick || ready && marks.Count == 0))
                    {
                        sel = MonitorAt(cur); mode = Mode.Ready;
                        Relayout(); SetCursor(cur, false); Invalidate();
                    }
                    return true;
                case Keys.C:
                    if (mode == Mode.Pick)
                    {
                        string hex = Hex(orig.Pixel(cur.X, cur.Y));
                        toast = App.TryClipboard(delegate { Clipboard.SetText(hex); }) ? "已复制 " + hex : "剪贴板被占用，请重试";
                        Invalidate();
                    }
                    return true;
            }
            int dx = 0, dy = 0;
            Keys key = k & Keys.KeyCode;
            if (doc)
            {
                int to = key == Keys.Up ? scroll - 80 : key == Keys.Down ? scroll + 80 : key == Keys.PageUp ? scroll - port.Height + 60
                    : key == Keys.PageDown ? scroll + port.Height - 60 : key == Keys.Home ? 0 : key == Keys.End ? orig.H : -1;
                if (key == Keys.Up || key == Keys.PageUp) to = Math.Max(0, to);
                if (to < 0) return false;
                ScrollTo(to);
                return true;
            }
            if (key == Keys.Left) dx = -1; else if (key == Keys.Right) dx = 1;
            else if (key == Keys.Up) dy = -1; else if (key == Keys.Down) dy = 1; else return false;
            if (mode == Mode.Pick) Cursor.Position = new Point(Cursor.Position.X + dx, Cursor.Position.Y + dy);
            else if (ready)
            {
                Rectangle n = sel;
                if ((k & Keys.Shift) != 0) { n.Width = Math.Max(1, n.Width + dx); n.Height = Math.Max(1, n.Height + dy); }
                else n.Offset(dx, dy);
                if (Clip(n) == n) { sel = n; Relayout(); Invalidate(); }
            }
            return true;
        }

        void End(Outcome o)
        {
            if (done || Busy) return;
            CommitText();
            Bitmap b = o == Outcome.Cancel || o == Outcome.Long ? null : canvas.Crop(doc ? new Rectangle(0, 0, orig.W, orig.H) : sel);
            var screenSel = new Rectangle(sel.X + vs.X, sel.Y + vs.Y, sel.Width, sel.Height);
            if (o == Outcome.Save)
            {
                Busy = true;                     // stay open: cancelling the dialog returns to editing
                bool saved;
                try { saved = App.SaveDialog(this, b); }
                finally { Busy = false; }
                b.Dispose(); b = null;
                if (!saved) return;
            }
            done = true;
            Hide();
            if (Done != null) Done(o, b, screenSel);
            Close();
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (!done && e.CloseReason == CloseReason.UserClosing) { e.Cancel = true; End(Outcome.Cancel); }
            base.OnFormClosing(e);
        }

        // ---------- painting ----------

        protected override void OnPaint(PaintEventArgs e) { Render(e.Graphics); }

        static string Hex(Color c) { return string.Format("#{0:X2}{1:X2}{2:X2}", c.R, c.G, c.B); }

        internal void Render(Graphics g)
        {
            bool picking = mode == Mode.Pick || mode == Mode.Drag;
            Rectangle s = mode == Mode.Pick || mode == Mode.Drag && sel.IsEmpty ? hover : sel;
            Native.GdiFlush();
            IntPtr dc = g.GetHdc();
            Native.BitBlt(dc, 0, 0, dim.W, dim.H, dim.Hdc, 0, 0, Native.SRCCOPY);
            Native.BitBlt(dc, s.X, s.Y, s.Width, s.Height, canvas.Hdc, s.X - Org.X, s.Y - Org.Y, Native.SRCCOPY);
            g.ReleaseHdc(dc);

            if (live != null)
            {
                DrawLive(g, s, live);
            }
            if (shown != null && live == null && (mode == Mode.Ready || mode == Mode.Stretch)) ShapeHandles(g, s);

            // Frame just outside the region, but never off the screen.
            Rectangle mon = Rectangle.Empty;
            foreach (Rectangle m in monitors) if (m.IntersectsWith(s)) mon = mon.IsEmpty ? m : Rectangle.Union(mon, m);
            int bw = Math.Max(2, (int)(3 * S)), k = bw / 2;
            Rectangle f0 = Rectangle.FromLTRB(Math.Max(mon.Left + k, s.Left - k), Math.Max(mon.Top + k, s.Top - k),
                Math.Min(mon.Right - k - 1, s.Right + k), Math.Min(mon.Bottom - k - 1, s.Bottom + k));
            g.SmoothingMode = SmoothingMode.None;
            using (var pen = new Pen(Theme.Accent, bw)) g.DrawRectangle(pen, f0);
            g.PixelOffsetMode = PixelOffsetMode.Half;              // coordinates are pixel edges, so whole numbers give sharp borders
            if (doc) ScrollBar(g); else if (!picking) Handles(g, f0);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (Font f = new Font("NSimSun", 14 * S, GraphicsUnit.Pixel))
            {
                string t = doc ? orig.W + " x " + orig.H : s.Width + " x " + s.Height;
                int tx = s.X + (int)(5 * S), ty = s.Top - (int)(22 * S);
                if (ty < MonitorAt(s.Location).Top)            // on the picture itself, which may be white
                {
                    ty = s.Top + (int)(8 * S);
                    Label(g, f, t, tx + 1, ty + 1, Color.Black);
                }
                Label(g, f, t, tx, ty, Color.White);
            }
            using (Font f = new Font("Microsoft YaHei UI", 12 * S, GraphicsUnit.Pixel))
            {
                if (picking) Magnifier(g, f);
                else if (mode == Mode.Ready) Toolbar(g, f);
            }
        }

        const TextFormatFlags Plain = TextFormatFlags.NoPadding | TextFormatFlags.NoPrefix | TextFormatFlags.SingleLine;

        /// <summary>Text through GDI, which hints it to whole pixels like the rest of Windows; GDI+ text looks soft beside it.</summary>
        static void Label(Graphics g, Font f, string t, int x, int y, Color c) { TextRenderer.DrawText(g, t, f, new Point(x, y), c, Plain); }
        static Size Measure(Graphics g, Font f, string t) { return TextRenderer.MeasureText(g, t, f, Size.Empty, Plain); }

        void Chip(Graphics g, Font f, string t, int x, int y, Size z)
        {
            using (var p = Theme.Round(new Rectangle(x, y, z.Width + (int)(16 * S), z.Height + (int)(8 * S)), 4 * S))
            using (var b = new SolidBrush(Color.FromArgb(50, 50, 52))) g.FillPath(b, p);
            Label(g, f, t, x + (int)(8 * S), y + (int)(4 * S), Color.White);
        }

        void DrawLive(Graphics g, Rectangle clip, Mark m)
        {
            GraphicsState st = g.Save();
            g.SetClip(clip);
            g.TranslateTransform(Org.X, Org.Y);
            DrawMark(g, m);
            g.Restore(st);
        }

        void ShapeHandles(Graphics g, Rectangle clip)
        {
            GraphicsState st = g.Save();
            g.SetClip(clip);
            g.TranslateTransform(Org.X, Org.Y);
            g.SmoothingMode = SmoothingMode.None;
            using (var line = new Pen(Theme.Accent, Math.Max(1, (int)S)))
            {
                if (shown.Tool == Tool.Ellipse) { line.DashStyle = DashStyle.Dash; g.DrawRectangle(line, shown.Box()); line.DashStyle = DashStyle.Solid; }
                int r = (int)(3 * S);
                foreach (KeyValuePair<Point, int> h in shown.Handles())
                {
                    g.FillRectangle(Brushes.White, h.Key.X - r, h.Key.Y - r, 2 * r + 1, 2 * r + 1);
                    g.DrawRectangle(line, h.Key.X - r, h.Key.Y - r, 2 * r, 2 * r);
                }
            }
            g.Restore(st);
        }

        void ScrollBar(Graphics g)
        {
            if (orig.H <= port.Height) return;
            float h = Math.Max(30 * S, (float)port.Height * port.Height / orig.H), y = port.Y + (port.Height - h) * scroll / (orig.H - port.Height);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (var p = Theme.Round(new RectangleF(port.Right - 9 * S, y, 6 * S, h), 3 * S))
            using (var b = new SolidBrush(Color.FromArgb(150, 90, 90, 90))) g.FillPath(b, p);
        }

        void Handles(Graphics g, Rectangle s)
        {
            int d = (int)(10 * S), r = d / 2;
            int[] xs = { s.Left, s.Left + s.Width / 2, s.Right }, ys = { s.Top, s.Top + s.Height / 2, s.Bottom };
            using (var b = new SolidBrush(Theme.Accent))
                for (int i = 0; i < 3; i++)
                    for (int j = 0; j < 3; j++)
                        if (i != 1 || j != 1) g.FillRectangle(b, xs[i] - r, ys[j] - r, d, d);
        }

        void Magnifier(Graphics g, Font f)
        {
            const int n = 17;
            int cell = Math.Max(7, (int)(8 * S)), d = n * cell;
            string[] lines =
            {
                "X " + (cur.X + vs.X) + "  Y " + (cur.Y + vs.Y) + "   " + Hex(orig.Pixel(cur.X, cur.Y)),
                toast ?? "C 复制颜色 · 右键退出", "单击选窗口 · 拖动选区域"
            };
            int lh = (int)(20 * S), H = d + lines.Length * lh + (int)(6 * S), off = (int)(20 * S);
            int W = Math.Max(d, (int)(180 * S));
            Rectangle m = MonitorAt(cur);
            int x = cur.X + off, y = cur.Y + off;
            if (x + W > m.Right) x = cur.X - off - W;
            if (y + H > m.Bottom) y = cur.Y - off - H;
            using (var b = new SolidBrush(Color.FromArgb(225, 30, 30, 32))) g.FillRectangle(b, x, y, W, H);
            int zx = x + (W - d) / 2;
            GraphicsState st = g.Save();
            g.SetClip(new Rectangle(zx, y, d, d));
            g.InterpolationMode = InterpolationMode.NearestNeighbor;
            g.PixelOffsetMode = PixelOffsetMode.Half;
            Rectangle src = new Rectangle(cur.X - n / 2, cur.Y - n / 2, n, n), ok = Clip(src);
            if (!ok.IsEmpty)
                g.DrawImage(orig.Bmp, new Rectangle(zx + (ok.X - src.X) * cell, y + (ok.Y - src.Y) * cell, ok.Width * cell, ok.Height * cell), ok, GraphicsUnit.Pixel);
            g.Restore(st);
            g.SmoothingMode = SmoothingMode.None;
            using (var b = new SolidBrush(Color.FromArgb(110, Theme.Accent)))
            {
                int c = n / 2 * cell;
                g.FillRectangle(b, zx, y + c, c, cell); g.FillRectangle(b, zx + c + cell, y + c, c, cell);
                g.FillRectangle(b, zx + c, y, cell, c); g.FillRectangle(b, zx + c, y + c + cell, cell, c);
            }
            g.DrawRectangle(Pens.White, x + .5f, y + .5f, W - 1, H - 1);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            for (int i = 0; i < lines.Length; i++) Label(g, f, lines[i], x + (int)(8 * S), y + d + (int)(5 * S) + i * lh, Color.White);
        }

        void Panel(Graphics g, Rectangle r)
        {
            for (int i = 3; i >= 1; i--)                              // soft shadow
                using (var p = Theme.Round(new RectangleF(r.X - i * S, r.Y - i * S + S, r.Width + 2 * i * S, r.Height + 2 * i * S), (8 + i) * S))
                using (var b = new SolidBrush(Color.FromArgb(16, 0, 0, 0))) g.FillPath(b, p);
            using (var p = Theme.Round(r, 8 * S))
            using (var b = new SolidBrush(Theme.Bar)) g.FillPath(b, p);
        }

        void Toolbar(Graphics g, Font f)
        {
            Panel(g, bar);
            using (var line = new SolidBrush(Theme.Line))
                foreach (int x in seps) g.FillRectangle(line, x, bar.Top, Math.Max(1, (int)S), bar.Height);
            if (!sub.IsEmpty) Panel(g, sub);
            foreach (Btn b in btns)
            {
                bool on = b.Id == tool.ToString().ToLowerInvariant() || b.Id == "size" && b.Arg == size || b.Id == "color" && b.Arg == color;
                if (b == hot)
                    using (var br = new SolidBrush(Theme.Hover))
                    using (var p = Theme.Round(Rectangle.Inflate(b.R, -(int)((bar.Contains(b.R.Location) ? 7 : 1) * S), -(int)((bar.Contains(b.R.Location) ? 7 : 1) * S)), 5 * S)) g.FillPath(br, p);
                DrawIcon(g, b, on);
            }
            if (hot != null && hot.Tip.Length > 0)
            {
                Size z = Measure(g, f, hot.Tip);
                int tw = z.Width + (int)(16 * S), th = z.Height + (int)(8 * S);
                Rectangle mon = MonitorAt(bar.Location);
                int y = (!sub.IsEmpty && sub.Bottom <= bar.Top ? sub.Top : bar.Top) - th - (int)(6 * S);
                if (y < mon.Top) y = bar.Bottom + (int)(6 * S);
                int x = hot.R.X + (hot.R.Width - tw) / 2;
                Chip(g, f, hot.Tip, Math.Max(mon.Left, Math.Min(mon.Right - tw, x)), y, z);
            }
        }

        void DrawIcon(Graphics g, Btn b, bool on)
        {
            float cx = b.R.X + b.R.Width / 2f, cy = b.R.Y + b.R.Height / 2f, u = S;
            Color c = on || b.Id == "ok" ? Theme.Accent : b.Id == "cancel" ? Theme.Red : Theme.Ink;
            if (b.Id == "undo" && past.Count == 0 && box == null) c = Theme.Faint;
            if (b.Id == "size")
            {
                float r = (2 + b.Arg * 1.8f) * u;
                using (var br = new SolidBrush(on ? Theme.Accent : Theme.Faint)) g.FillEllipse(br, cx - r, cy - r, 2 * r, 2 * r);
            }
            else if (b.Id == "color")
            {
                using (var q = new SolidBrush(Theme.Palette[b.Arg])) g.FillEllipse(q, cx - 8 * u, cy - 8 * u, 16 * u, 16 * u);
                if (b.Arg == Theme.Palette.Length - 1) using (var q = new Pen(Theme.Faint, u)) g.DrawEllipse(q, cx - 8 * u, cy - 8 * u, 16 * u, 16 * u);
                if (on) using (var q = new Pen(Theme.Accent, 1.6f * u)) g.DrawEllipse(q, cx - 11 * u, cy - 11 * u, 22 * u, 22 * u);
            }
            else Icons.Draw(g, b.Id, cx, cy, u, c);
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                if (mosaicBrush != null) mosaicBrush.Dispose();
                if (mosaic != null) mosaic.Dispose();
                orig.Dispose(); dim.Dispose(); canvas.Dispose();
            }
            base.Dispose(disposing);
        }
    }
}
