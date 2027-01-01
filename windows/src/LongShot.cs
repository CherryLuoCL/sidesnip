using System;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace Sidesnip
{
    enum LongEnd { Cancel, Edit, Save, Copy }

    /// <summary>Helper window that never takes the focus and never shows up in a capture.</summary>
    class Ghost : Form
    {
        readonly int style;
        public Ghost(Rectangle bounds, bool clickThrough)
        {
            style = 0x08000000 | 0x80 | (clickThrough ? 0x20 : 0);
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer, true);
            AutoScaleMode = AutoScaleMode.None;
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false; TopMost = true;
            StartPosition = FormStartPosition.Manual;
            Bounds = bounds;
        }
        protected override bool ShowWithoutActivation { get { return true; } }
        protected override CreateParams CreateParams { get { CreateParams p = base.CreateParams; p.ExStyle |= style; return p; } }
        protected override void OnHandleCreated(EventArgs e) { base.OnHandleCreated(e); Native.SetWindowDisplayAffinity(Handle, 0x11); }
    }

    /// <summary>The growing picture beside the region. Once it is taller than the window it follows the part that is on screen, up or down.</summary>
    sealed class PreviewForm : Ghost
    {
        static readonly Color Clear = Color.FromArgb(1, 2, 3);
        public readonly Thumb Thumb;
        public bool Dot;
        public string Hint = "向上或向下滚动，自动拼接";
        readonly float s;

        public PreviewForm(Rectangle bounds, float scale) : base(bounds, true)
        {
            s = scale; Thumb = new Thumb(bounds.Width);
            BackColor = Clear; TransparencyKey = Clear;
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.Clear(Clear);
            lock (Thumb.Gate)
                if (Thumb.Rows > 0)
                {
                    int vis = Math.Min(Thumb.Rows, Height), from = Math.Max(0, Math.Min(Thumb.Rows - vis, Thumb.Focus - vis / 2));
                    GCHandle pin = GCHandle.Alloc(Thumb.Pix, GCHandleType.Pinned);
                    try
                    {
                        using (var b = new Bitmap(Thumb.W, vis, Thumb.W * 4, PixelFormat.Format32bppRgb, pin.AddrOfPinnedObject() + from * Thumb.W * 4))
                            g.DrawImage(b, new Rectangle(0, Height - vis, Thumb.W, vis), new Rectangle(0, 0, Thumb.W, vis), GraphicsUnit.Pixel);
                    }
                    finally { pin.Free(); }
                }
            using (var b = new SolidBrush(Color.FromArgb(50, 50, Dot ? 52 : 54))) g.FillRectangle(b, Width - 1, Height - 1, 1, 1);
            if (Hint == null) return;
            using (var f = new Font("Microsoft YaHei UI", 12 * s, GraphicsUnit.Pixel))
            {
                int h = (int)(30 * s);
                var r = new Rectangle(0, Height - h, Width, h);
                using (var b = new SolidBrush(Color.FromArgb(50, 50, 52))) g.FillRectangle(b, r.X, r.Y, r.Width, r.Height - 1);
                TextRenderer.DrawText(g, Hint, f, r, Color.White, Color.FromArgb(50, 50, 52), TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis);
            }
        }
    }

    /// <summary>
    /// Long screenshot, laid out like WeChat's: dimmed surroundings, four buttons in the corner of the region, live preview.
    /// One thread captures every screen update, another joins the frames, so neither scrolling nor the UI has to wait.
    /// </summary>
    sealed class LongShot : Ghost
    {
        static readonly string[] Ids = { "edit", "save", "cancel", "ok" };
        readonly Rectangle region;
        readonly float s;
        readonly Ghost dim;
        internal readonly PreviewForm preview;
        readonly Stitcher st;
        readonly BlockingCollection<int[]> queue = new BlockingCollection<int[]>(), free = new BlockingCollection<int[]>();
        readonly Thread grabber, joiner;
        volatile bool stop;
        int spare;                                   // frame buffers that may still be allocated; they bridge a slow moment
        int repaintPending, hot = -1;
        bool closing;
        internal int Captured, Joined, Lost; internal bool Fast; internal long GrabMs, JoinMs;      // for measuring
        /// <summary>Called once on the UI thread; the image is null when cancelled.</summary>
        public Action<Bitmap, LongEnd> Done;

        static Rectangle BarFor(Rectangle r, Rectangle mon, float s)
        {
            int w = (int)(212 * s), h = (int)(48 * s), gap = (int)(10 * s);
            if (r.Width >= w * 1.3 && r.Height >= h * 3) return new Rectangle(r.Right - w, r.Top, w, h);
            int x = Math.Max(mon.Left, Math.Min(mon.Right - w, r.Right - w));       // small region: beside it, not on it
            return new Rectangle(x, r.Bottom + gap + h <= mon.Bottom ? r.Bottom + gap : Math.Max(mon.Top, r.Top - gap - h), w, h);
        }

        /// <summary>30 % of the region's width, to its right, else to its left, else over its lower right corner.</summary>
        internal static Rectangle PreviewFor(Rectangle r, Rectangle mon, float s)
        {
            int gap = (int)(10 * s), min = (int)(150 * s), want = Math.Max(min, Math.Min((int)(384 * s), r.Width * 3 / 10));
            int right = mon.Right - r.Right - gap, left = r.Left - mon.Left - gap;
            int bottom = Math.Min(mon.Bottom, Math.Max(r.Bottom, mon.Top + (int)(420 * s))), h = bottom - mon.Top - gap;
            if (right >= min) { int w = Math.Min(want, right); return new Rectangle(r.Right + gap, bottom - h, w, h); }
            if (left >= min) { int w = Math.Min(want, left); return new Rectangle(r.Left - gap - w, bottom - h, w, h); }
            int iw = Math.Min(want, (int)(220 * s));
            return new Rectangle(r.Right - gap - iw, r.Top + r.Height * 2 / 5, iw, r.Height * 3 / 5 - gap);
        }

        public LongShot(Rectangle screenRegion, Rectangle monitor, float scale) : base(BarFor(screenRegion, monitor, scale), false)
        {
            region = screenRegion; s = scale;
            BackColor = Theme.Bar;
            Rectangle vs = SystemInformation.VirtualScreen;
            dim = new Ghost(vs, false) { BackColor = Color.Black, Opacity = 0.55 };
            var hole = new Region(new Rectangle(0, 0, vs.Width, vs.Height));
            hole.Exclude(new Rectangle(region.X - vs.X, region.Y - vs.Y, region.Width, region.Height));
            dim.Region = hole;
            preview = new PreviewForm(PreviewFor(region, monitor, s), s);
            st = new Stitcher(region.Width, region.Height);
            spare = (int)Math.Max(6, Math.Min(48, 256000000L / (4L * region.Width * region.Height)));
            grabber = new Thread(GrabLoop) { IsBackground = true, Name = "LongShot grab", Priority = ThreadPriority.AboveNormal };
            joiner = new Thread(JoinLoop) { IsBackground = true, Name = "LongShot join" };
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            int round = 2;                                     // smooth corners from Windows 11; older versions get cut ones
            if (Native.DwmSetWindowAttribute(Handle, 33, ref round, 4) != 0)
                using (GraphicsPath p = Theme.Round(new RectangleF(0, 0, Width, Height), 8 * s)) Region = new Region(p);
        }

        protected override void OnShown(EventArgs e)
        {
            base.OnShown(e);
            dim.Show(); preview.Show(); BringToFront();
            Native.RegisterHotKey(Handle, 1, 0, 0x1B);         // the scrolled window keeps the focus, so Esc needs this
            grabber.Start(); joiner.Start();
        }

        int[] NextBuffer()
        {
            int[] f;
            if (free.TryTake(out f)) return f;
            if (spare > 0) { spare--; return new int[region.Width * region.Height]; }
            return free.TryTake(out f, 50) ? f : null;
        }

        void GrabLoop()
        {
            var seen = new int[region.Width * region.Height];
            var clock = Stopwatch.StartNew();
            long next = 0;
            // Opening the fast way takes about 0.3 s, so begin with the ordinary one and change over when both show the same.
            Task<Duplicator> opening = Task.Run(delegate { return Duplicator.TryCreate(region); });
            Duplicator fast = null; int tries = 0;
            using (var surf = new Surface(region.Width, region.Height))
                try
                {
                    int[] f = null;
                    for (bool final = false; !final; )
                    {
                        final = stop;                          // one last look after the user pressed a button
                        if (f == null && (f = NextBuffer()) == null) { if (final && queue.Count > 0) final = false; continue; }
                        try
                        {
                            long t0 = clock.ElapsedMilliseconds;
                            if (fast == null && opening != null && opening.IsCompleted) { fast = opening.Result; opening = null; Nudge(); }
                            if (Fast) { if (!fast.Grab(f, final ? 0 : 50)) continue; }
                            else
                            {
                                bool pair = false;
                                if (fast != null && !final) pair = fast.Grab(f, 8);
                                else if (!final)
                                {
                                    Native.DwmFlush();
                                    if (clock.ElapsedMilliseconds < next) continue;
                                    t0 = clock.ElapsedMilliseconds; next = t0 + 5;
                                }
                                surf.Grab(region);
                                if (pair && fast.Matches(f, surf)) Fast = true;
                                else
                                {
                                    Marshal.Copy(surf.Bits, f, 0, f.Length);
                                    if (pair && ++tries > 200) { fast.Dispose(); fast = null; } else if (fast != null) Nudge();
                                }
                            }
                            GrabMs += clock.ElapsedMilliseconds - t0;
                        }
                        catch (COMException) { if (fast != null) fast.Dispose(); fast = null; Fast = false; continue; }      // go on the ordinary way
                        catch (InvalidOperationException) { Thread.Sleep(100); continue; }                 // e.g. screen locked
                        if (Captured > 0 && Surface.Same(f, seen)) continue;
                        Buffer.BlockCopy(f, 0, seen, 0, seen.Length * 4);
                        Captured++;
                        queue.Add(f); f = null;
                    }
                }
                catch (Exception ex) { App.Log(ex); }
                finally
                {
                    queue.CompleteAdding();
                    if (fast != null) fast.Dispose();
                    if (opening != null) opening.ContinueWith(delegate(Task<Duplicator> t) { if (t.Status == TaskStatus.RanToCompletion && t.Result != null) t.Result.Dispose(); });
                }
        }

        /// <summary>Changes one dot of the preview: the graphics card only hands over an image when something was drawn.</summary>
        void Nudge()
        {
            try { BeginInvoke((Action)delegate { preview.Dot = !preview.Dot; preview.Refresh(); }); }
            catch (InvalidOperationException) { }
        }

        void JoinLoop()
        {
            var clock = Stopwatch.StartNew(); long shown = -100; bool dirty = false;
            try
            {
                while (!queue.IsCompleted)
                {
                    int[] f;
                    long wait = shown + (queue.Count > 0 ? 33 : 8) - clock.ElapsedMilliseconds;       // the preview may lag a little, the joining not
                    if (!dirty || wait > 0)
                    {
                        if (queue.TryTake(out f, dirty ? (int)wait : 100)) dirty |= Join(f, clock);
                        continue;
                    }
                    dirty = false;
                    if (stop) continue;
                    preview.Thumb.Update(st);
                    shown = clock.ElapsedMilliseconds;
                    if (Interlocked.Exchange(ref repaintPending, 1) == 0)
                        try { BeginInvoke((Action)delegate { repaintPending = 0; preview.Refresh(); }); }
                        catch (InvalidOperationException) { }              // window is already gone
                }
            }
            catch (Exception ex) { App.Log(ex); }
        }

        /// <summary>True if the preview has to change.</summary>
        bool Join(int[] f, Stopwatch clock)
        {
            long t0 = clock.ElapsedMilliseconds;
            Feed r = st.Add(f);
            JoinMs += clock.ElapsedMilliseconds - t0; Joined++; if (r == Feed.Lost) Lost++;
            free.Add(f);
            string old = preview.Hint;
const string tooFast = "滚得太快，往回滚一点";
            preview.Hint = r == Feed.Lost ? tooFast : r == Feed.Full ? "已到最大长度" : r == Feed.First || r == Feed.Same && old != tooFast ? old : null;
            return r != Feed.Same || old != preview.Hint;
        }

        public async void Finish(LongEnd how)
        {
            if (closing) return;
            closing = true; stop = true;
            Hide(); dim.Hide(); preview.Hide();
            Bitmap b = null;
            try
            {
                b = await Task.Run(delegate
                {
                    if (grabber.IsAlive) grabber.Join();
                    if (joiner.IsAlive) joiner.Join();
                    return how != LongEnd.Cancel && st.Rows > 0 ? st.Result() : null;
                });
            }
            catch (Exception ex) { App.Log(ex); }
            if (Done != null) Done(b, how);
            Close();
        }

        // ---------- the four buttons ----------

        int At(Point p) { int i = (int)((p.X - 2 * s) / (52 * s)); return i >= 0 && i < 4 && ClientRectangle.Contains(p) ? i : -1; }
        protected override void OnMouseMove(MouseEventArgs e) { Cursor = Cursors.Hand; int h = At(e.Location); if (h != hot) { hot = h; Invalidate(); } }
        protected override void OnMouseLeave(EventArgs e) { hot = -1; Invalidate(); }
        protected override void OnMouseUp(MouseEventArgs e)
        {
            int i = At(e.Location);
            if (e.Button == MouseButtons.Left && i >= 0) Finish(new[] { LongEnd.Edit, LongEnd.Save, LongEnd.Cancel, LongEnd.Copy }[i]);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            e.Graphics.Clear(Theme.Bar);
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            e.Graphics.PixelOffsetMode = PixelOffsetMode.Half;
            for (int i = 0; i < 4; i++)
            {
                float cx = (27 + 52 * i) * s;
                if (i == hot)
                    using (var b = new SolidBrush(Theme.Hover))
                    using (GraphicsPath p = Theme.Round(new RectangleF(cx - 17 * s, 7 * s, 34 * s, 34 * s), 5 * s)) e.Graphics.FillPath(b, p);
                Icons.Draw(e.Graphics, Ids[i], cx, Height / 2f, s, i == 2 ? Theme.Red : i == 3 ? Theme.Accent : Theme.Ink);
            }
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == 0x312) { Finish(LongEnd.Cancel); return; }
            base.WndProc(ref m);
        }

        protected override void OnFormClosed(FormClosedEventArgs e) { Native.UnregisterHotKey(Handle, 1); base.OnFormClosed(e); }

        protected override void Dispose(bool disposing)
        {
            stop = true;
            if (disposing) { dim.Dispose(); preview.Dispose(); }
            base.Dispose(disposing);
        }
    }
}
