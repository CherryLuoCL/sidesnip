using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace Sidesnip
{
    /// <summary>
    /// Drives the real overlay with synthetic pictures and synthetic clicks.
    /// Nothing is shown on screen, the mouse is not moved and the clipboard is not touched.
    /// </summary>
    static class Tests
    {
        static int failed;
        static string dir;

        static void Check(bool ok, string what)
        {
            Console.WriteLine((ok ? "  ok    " : "  FAIL  ") + what);
            if (!ok) failed++;
        }

        [STAThread]
        static int Main(string[] args)
        {
            dir = args[0];
            Console.OutputEncoding = System.Text.Encoding.UTF8;
            string part = args.Length > 1 ? args[1] : "all";       // the parts are independent and can run at the same time
            if (part == "all" || part == "ui")
            {
                WindowPicking(); Annotating(); Stretching(); EdgesAndKeys(); MixedMonitors(); LongEditing(); Files(); WeChatLook(); Shortcut();
                using (var b = new Bitmap(256, 256))
                {
                    using (Graphics g = Graphics.FromImage(b)) App.DrawLogo(g, 256);
                    b.Save(Path.Combine(dir, "logo.png"));
                }
            }
            if (part == "all" || part == "join") Stitching();
            if (part == "all" || part == "up") using (Bitmap page = Page(700, 3000)) { Panes(page); Upwards(page); InPlace(page); }
            if (part == "all" || part == "speed") Speed();
            Console.WriteLine(failed == 0 ? "ALL PASSED" : failed + " FAILED");
            return failed;
        }

        static void Shortcut()
        {
            Console.WriteLine("Keyboard shortcut");
            const Keys all = Keys.Control | Keys.Alt | Keys.Shift;
            Check(HotKey.Name(HotKey.Standard) == "Ctrl+Shift+A" && HotKey.Name(Keys.Alt | Keys.D1) == "Alt+1" && HotKey.Name(Keys.F5) == "F5" && HotKey.Name(Keys.None) == "未设置", "names");
            Check(HotKey.Problem(HotKey.Standard) == null && HotKey.Problem(Keys.F1) == null && HotKey.Problem(Keys.Alt | Keys.A) == null, "good choices");
            Check(HotKey.Problem(Keys.A) != null && HotKey.Problem(Keys.Shift | Keys.A) != null && HotKey.Problem(Keys.Control | Keys.C) != null && HotKey.Problem(Keys.Alt | Keys.F4) != null, "bad choices are refused");

            int n = 0;
            using (var a = new HotKey(delegate { n++; })) using (var b = new HotKey(delegate { n += 100; }))      // F22 to F24: no keyboard has them
            {
                Check(a.Set(all | Keys.F24) && a.Working, "registered");
                Check(!b.Set(all | Keys.F24) && !b.Working && b.Combo == (all | Keys.F24), "one that is taken is reported");
                SendMessage(a.Handle, 0x312, (IntPtr)1, IntPtr.Zero);
                Check(n == 1, "answers");
                a.Pause(); SendMessage(a.Handle, 0x312, (IntPtr)1, IntPtr.Zero);
                Check(n == 1 && b.Set(all | Keys.F24), "resting, it answers nothing and leaves the key to others");
                b.Set(Keys.None); a.Set(all | Keys.F24);

                using (var d = new KeyDialog(a))
                {
                    IntPtr h = d.Handle;
                    Check(!a.Working, "rests while a new one is chosen");
                    d.Press(Keys.A); d.Press(Keys.Control | Keys.ControlKey);
                    Check(a.Combo == (all | Keys.F24) && d.DialogResult == DialogResult.None, "waits on after a bad choice");
                    using (var b2 = new Bitmap(d.Width, d.Height)) { d.DrawToBitmap(b2, new Rectangle(Point.Empty, d.Size)); b2.Save(Path.Combine(dir, "9-shortcut.png")); }
                    b.Set(all | Keys.F23); d.Press(all | Keys.F23);
                    Check(d.DialogResult == DialogResult.None && !a.Working, "waits on when the key is taken");
                    d.Press(all | Keys.F22);
                    Check(d.DialogResult == DialogResult.OK && a.Working && a.Combo == (all | Keys.F22), "takes a good one");
                }
            }
        }
        [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);

        // ---------- fixtures ----------

        static Surface Desk(int w, int h)
        {
            var s = new Surface(w, h);
            using (Graphics g = Graphics.FromImage(s.Bmp))
            using (var f = new Font("Microsoft YaHei UI", 18, GraphicsUnit.Pixel))
            {
                g.Clear(Color.FromArgb(60, 110, 160));
                g.FillRectangle(Brushes.White, 200, 120, 900, 560);
                g.FillRectangle(Brushes.Gainsboro, 200, 120, 900, 36);
                for (int i = 0; i < 18; i++) g.DrawString("第 " + (i + 1) + " 行：示例窗口里的文字 sample text " + i * 137, f, Brushes.Black, 230, 170 + i * 27);
            }
            return s;
        }

        static List<WinNode> Wins()
        {
            var w = new WinNode { R = new Rectangle(200, 120, 900, 560) };
            w.Children.Add(new Rectangle(200, 156, 900, 524));
            return new List<WinNode> { w, new WinNode { R = new Rectangle(0, 0, 5000, 5000), Desktop = true } };
        }

        static Outcome got; static Bitmap img; static Rectangle at;

        static Overlay Open(int w, int h)
        {
            var r = new Rectangle(0, 0, w, h);
            var o = new Overlay(Desk(w, h), r, Wins(), new[] { r });
            got = (Outcome)(-1); img = null;
            o.Done = delegate(Outcome x, Bitmap b, Rectangle q) { got = x; img = b; at = q; };
            return o;
        }

        static void Shot(Overlay o, int w, int h, string name)
        {
            using (var b = new Bitmap(w, h, PixelFormat.Format32bppRgb))
            {
                using (Graphics g = Graphics.FromImage(b)) o.Render(g);
                b.Save(Path.Combine(dir, name));
            }
        }

        static void Drag(Overlay o, int x0, int y0, int x1, int y1)
        {
            o.MoveTo(new Point(x0, y0));
            o.Down(new Point(x0, y0), MouseButtons.Left, 1);
            for (int i = 1; i <= 12; i++) o.MoveTo(new Point(x0 + (x1 - x0) * i / 12, y0 + (y1 - y0) * i / 12));
            o.Up(new Point(x1, y1));
        }

        static void Click(Overlay o, Point p) { o.MoveTo(p); o.Down(p, MouseButtons.Left, 1); o.Up(p); }
        static void Click(Overlay o, string id, int arg = 0) { Click(o, o.ButtonCenter(id, arg)); }

        // ---------- tests ----------

        static void WindowPicking()
        {
            Console.WriteLine("Window detection");
            Overlay o = Open(1400, 800);
            o.MoveTo(new Point(300, 130));
            Check(o.hover == new Rectangle(200, 120, 900, 560), "title bar suggests the whole window");
            o.MoveTo(new Point(600, 400));
            Check(o.hover == new Rectangle(200, 156, 900, 524), "content suggests the inner panel");
            Shot(o, 1400, 800, "1-pick.png");
            Click(o, new Point(600, 400));
            Check(o.mode == Overlay.Mode.Ready && o.sel == new Rectangle(200, 156, 900, 524), "click selects it");
            o.Down(new Point(5, 5), MouseButtons.Right, 1);
            Check(o.mode == Overlay.Mode.Pick, "right click goes back to picking");
            o.MoveTo(new Point(20, 20));
            Check(o.hover == new Rectangle(0, 0, 1400, 800), "desktop suggests the full monitor");
            o.Down(new Point(5, 5), MouseButtons.Right, 1);
            Check(got == Outcome.Cancel, "right click again leaves");
            o.Dispose();
        }

        static void Annotating()
        {
            Console.WriteLine("Region and annotations");
            Overlay o = Open(1400, 800);
            Drag(o, 1000, 600, 210, 160);
            Check(o.sel == new Rectangle(210, 160, 791, 441), "dragging up-left gives the right region " + o.sel);
            Shot(o, 1400, 800, "2-ready.png");
            Drag(o, 400, 300, 410, 320);
            Check(o.sel == new Rectangle(220, 180, 791, 441), "drag inside moves it");
            Drag(o, 220 + 791, 400, 1101, 400);
            Check(o.sel == new Rectangle(220, 180, 881, 441), "drag an edge resizes it " + o.sel);

            Click(o, "rect"); Drag(o, 250, 200, 420, 260);
            Click(o, "ellipse"); Click(o, "color", 3); Drag(o, 450, 200, 620, 270);
            Click(o, "arrow"); Click(o, "size", 1); Click(o, "color", 0); Drag(o, 900, 420, 700, 260);
            Click(o, "pen"); Click(o, "color", 2); Drag(o, 260, 520, 500, 560);
            Click(o, "mosaic"); Click(o, "size", 2); Drag(o, 260, 400, 560, 400);
            Click(o, "text"); Click(o, "size", 1); Click(o, "color", 0);
            o.Down(new Point(640, 540), MouseButtons.Left, 1);
            o.TypeForTest("重点看这里 OK\r\n第二行");
            o.Down(new Point(300, 300), MouseButtons.Left, 1);
            Check(o.marks.Count == 6, "six annotations placed: " + o.marks.Count);
            Click(o, "text");
            o.MoveTo(o.ButtonCenter("long", 0));
            Shot(o, 1400, 800, "3-marks.png");
            Click(o, "text");
            Click(o, "undo"); o.HandleKey(Keys.Control | Keys.Z);
            Check(o.marks.Count == 4, "undo button and Ctrl+Z take back one each");
            o.HandleKey(Keys.Control | Keys.Y);
            Check(o.marks.Count == 5 && o.marks[4].Tool == Tool.Mosaic, "Ctrl+Y brings one back");
            Rectangle s = o.sel;
            o.HandleKey(Keys.Enter);
            Check(got == Outcome.Copy && img.Size == s.Size && at == s, "Enter returns the region");
            Check(img.PixelFormat == PixelFormat.Format24bppRgb, "no alpha channel in the result");
            img.Save(Path.Combine(dir, "4-result.png"));
            using (Surface d = Desk(1400, 800))
            {
                Check(img.GetPixel(20, 400) == Color.FromArgb(255, d.Bmp.GetPixel(240, 580)), "untouched pixels are exact");
                int diff = 0;
                for (int x = 300; x < 540; x++) if (img.GetPixel(x - s.X, 400 - s.Y).ToArgb() != d.Bmp.GetPixel(x, 400).ToArgb()) diff++;
                Check(diff > 50, "mosaic really replaces the text: " + diff);
            }
            o.Dispose();
        }

        static void Stretching()
        {
            Console.WriteLine("Stretching shapes");
            Overlay o = Open(1400, 800);
            Drag(o, 210, 160, 1050, 660);
            Click(o, "ellipse"); Drag(o, 400, 250, 600, 450);
            var start = new Rectangle(400, 250, 200, 200);
            Check(o.marks.Count == 1 && o.marks[0].Box() == start, "circle drawn " + o.marks[0].Box());
            o.MoveTo(new Point(900, 600)); Check(o.shown == null, "no handles while the pointer is elsewhere");
            o.MoveTo(new Point(600, 350)); Check(o.shown == o.marks[0] && o.Cursor == Cursors.SizeWE, "touching its right side shows handles and a sideways arrow");
            Shot(o, 1400, 800, "13-stretch.png");
            Drag(o, 600, 350, 700, 380);
            Check(o.marks.Count == 1 && o.marks[0].Box() == new Rectangle(400, 250, 300, 200), "with the circle tool still on, pulling the right side widens it " + o.marks[0].Box());
            Drag(o, 550, 250, 560, 200);
            Check(o.marks[0].Box() == new Rectangle(400, 200, 300, 250), "pulling the top makes it taller " + o.marks[0].Box());
            Drag(o, 700, 450, 720, 480);
            Check(o.marks[0].Box() == new Rectangle(400, 200, 320, 280), "corner handle moves two sides " + o.marks[0].Box());
            Shot(o, 1400, 800, "14-stretched.png");
            Drag(o, 520, 300, 600, 360);
            Check(o.marks.Count == 2, "inside the circle a new one can still be drawn");
            o.HandleKey(Keys.Control | Keys.Z);
            o.HandleKey(Keys.Control | Keys.Z); Check(o.marks.Count == 1 && o.marks[0].Box() == new Rectangle(400, 200, 300, 250), "undo takes back one stretch");
            o.HandleKey(Keys.Control | Keys.Z); o.HandleKey(Keys.Control | Keys.Z);
            Check(o.marks[0].Box() == start, "and the others, back to the circle as drawn");
            o.HandleKey(Keys.Control | Keys.Y); Check(o.marks[0].Box().Width == 300, "redo");
            o.HandleKey(Keys.Control | Keys.Z);
            Click(o, new Point(600, 350)); Check(o.marks[0].Box() == start, "a click alone changes nothing");
            Click(o, "rect"); Drag(o, 800, 250, 900, 350);
            Drag(o, 850, 350, 850, 420); Check(o.marks[1].Box() == new Rectangle(800, 250, 100, 170), "square: bottom side " + o.marks[1].Box());
            Drag(o, 800, 300, 960, 300); Check(o.marks[1].Box() == new Rectangle(900, 250, 60, 170), "pulled across the other side it turns over " + o.marks[1].Box());
            Drag(o, 400, 350, 350, 350); Check(o.marks[0].Box() == new Rectangle(350, 250, 250, 200), "the circle can be stretched with the square tool on");
            Click(o, "arrow"); Drag(o, 300, 600, 500, 600); Drag(o, 500, 600, 560, 520);
            Check(o.marks.Count == 3 && o.marks[2].P[1] == new Point(560, 520) && o.marks[2].P[0] == new Point(300, 600), "arrow: its tip can be moved");
            Click(o, "arrow");
            Rectangle sel = o.sel;
            Drag(o, 600, 350, 640, 350); Check(o.sel == sel && o.marks[0].Box().Width == 290, "also without any tool, and the region stays put");
            o.HandleKey(Keys.Enter);
            bool handles = false;
            for (int y = 0; y < img.Height; y++) for (int x = 0; x < img.Width; x++) if (img.GetPixel(x, y).ToArgb() == Theme.Accent.ToArgb()) handles = true;
            Check(!handles, "handles are not in the finished picture");
            o.Dispose();
        }

        // Same region as in the WeChat screenshot the design follows; numbers measured there.
        static void WeChatLook()
        {
            Console.WriteLine("Toolbar as in WeChat");
            Overlay o = Open(1645, 1100);
            Drag(o, 11, 57, 1631, 904);
            Check(o.sel == new Rectangle(11, 57, 1621, 848), "region " + o.sel);
            Point no = o.ButtonCenter("cancel", 0), ok = o.ButtonCenter("ok", 0), r = o.ButtonCenter("rect", 0);
            Check(Math.Abs(ok.X - 1604) < 2 && Math.Abs(no.X - 1556) < 2 && Math.Abs(ok.Y - 943) < 2, "buttons at the same place and distance");
            foreach (string id in new[] { "emoji", "translate", "ocr", "pin", "forward", "number" })
            {
                bool gone = false;
                try { o.ButtonCenter(id, 0); } catch (ArgumentException) { gone = true; }
                Check(gone, "no " + id + " button");
            }
            o.MoveTo(new Point(600, 500));
            Shot(o, 1645, 1100, "0-wechat.png");
            using (var b = new Bitmap(Path.Combine(dir, "0-wechat.png")))
            {
                // WeChat's square, read from left to right: 250 76 163 250 ... 250 163 76 250.
                int[] want = { 250, 76, 163, 250 }; int off = 0;
                for (int i = 0; i < 4; i++)
                {
                    off = Math.Max(off, Math.Abs(b.GetPixel(r.X - 10 + i, r.Y).R - want[i])); off = Math.Max(off, Math.Abs(b.GetPixel(r.X + 9 - i, r.Y).R - want[i]));
                    off = Math.Max(off, Math.Abs(b.GetPixel(r.X, r.Y - 10 + i).R - want[i])); off = Math.Max(off, Math.Abs(b.GetPixel(r.X, r.Y + 9 - i).R - want[i]));
                }
                Check(off <= 3, "icon outline is as sharp as WeChat's, largest difference in brightness: " + off);
                Check(b.GetPixel(1500, ok.Y - 24).R == 250 && b.GetPixel(1500, ok.Y + 23).R == 250 && b.GetPixel(1500, ok.Y - 25).R < 100 && b.GetPixel(1500, ok.Y + 24).R < 100, "toolbar has no grey border");
            }
            o.Dispose();
        }

        static void EdgesAndKeys()
        {
            Console.WriteLine("Edges and keys");
            Overlay o = Open(1400, 800);
            Drag(o, 0, 0, 1399, 799);
            Check(o.sel == new Rectangle(0, 0, 1400, 800), "full screen reachable by dragging");
            Click(o, "rect");
            Point p = o.ButtonCenter("ok", 0);
            Check(new Rectangle(0, 0, 1400, 800).Contains(p), "toolbar stays on screen for a full-screen region");
            Shot(o, 1400, 800, "5-full.png");
            o.Down(p, MouseButtons.Left, 1);
            Check(got == Outcome.Copy && img.Width == 1400, "OK button works there");
            o.Dispose();

            o = Open(1400, 800);
            o.HandleKey(Keys.Control | Keys.A);
            Check(o.sel == new Rectangle(0, 0, 1400, 800), "Ctrl+A takes the monitor");
            o.Dispose();

            o = Open(1400, 800);
            Drag(o, 1300, 700, 1399, 799);
            Check(new Rectangle(0, 0, 1400, 800).Contains(o.ButtonCenter("rect", 0)), "toolbar on screen for a corner region");
            Drag(o, 1300, 700, 1395, 795);
            Check(!o.sel.Equals(Rectangle.Empty), "collapsing a corner keeps a valid region " + o.sel);
            o.HandleKey(Keys.Left); o.HandleKey(Keys.Shift | Keys.Left);
            o.SideButton();
            Check(got == Outcome.Copy && img != null, "side button finishes when a region is chosen");
            o.Dispose();

            o = Open(1400, 800); o.SideButton();
            Check(got == Outcome.Cancel, "side button leaves when nothing is chosen");
            o.Dispose();
            foreach (string id in new[] { "long", "cancel" })
            {
                o = Open(1400, 800); Drag(o, 300, 200, 700, 500);
                o.Down(o.ButtonCenter(id, 0), MouseButtons.Left, 1);
                Check(got.ToString().ToLowerInvariant() == id && img == null, id + " button");
                o.Dispose();
            }
        }

        static void MixedMonitors()
        {
            Console.WriteLine("Two monitors, one left of the main one");
            var vs = new Rectangle(-1000, -100, 2400, 900);
            var o = new Overlay(new Surface(2400, 900), vs, new List<WinNode>(), new[] { new Rectangle(0, 0, 1400, 800), new Rectangle(-1000, -100, 1000, 700) });
            o.Done = delegate(Outcome x, Bitmap b, Rectangle q) { got = x; img = b; at = q; };
            o.MoveTo(new Point(50, 50));
            Check(o.hover == new Rectangle(0, 0, 1000, 700), "hover stays on the left monitor " + o.hover);
            Drag(o, 100, 100, 299, 299);
            o.HandleKey(Keys.Enter);
            Check(at == new Rectangle(-900, 0, 200, 200), "screen position is right with a negative origin " + at);
            o.Dispose();
        }

        // A page 3000 px tall with a fixed header, footer, side bar and a moving scroll bar.
        static int[] Frame(Bitmap page, int w, int h, int y, bool chrome)
        {
            using (var b = new Bitmap(w, h, PixelFormat.Format32bppRgb))
            {
                using (Graphics g = Graphics.FromImage(b))
                {
                    g.DrawImage(page, new Rectangle(0, 0, w, h), new Rectangle(0, y, w, h), GraphicsUnit.Pixel);
                    if (chrome)
                    {
                        g.FillRectangle(Brushes.SteelBlue, 0, 0, w, 50);
                        g.FillRectangle(Brushes.DarkSlateGray, 0, h - 40, w, 40);
                        g.FillRectangle(Brushes.LightGray, w - 12, 0, 12, h);
                        g.FillRectangle(Brushes.Gray, w - 12, y * h / 3000, 12, 60);
                    }
                }
                BitmapData d = b.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppRgb);
                var f = new int[w * h];
                Marshal.Copy(d.Scan0, f, 0, f.Length);
                b.UnlockBits(d);
                return f;
            }
        }

        internal static Bitmap Page(int w, int h)
        {
            var b = new Bitmap(w, h, PixelFormat.Format32bppRgb);
            using (Graphics g = Graphics.FromImage(b))
            using (var f = new Font("Microsoft YaHei UI", 16, GraphicsUnit.Pixel))
            {
                g.Clear(Color.White);
                var r = new Random(5);
                for (int y = 60, i = 0; y < h - 60; y += r.Next(4) == 0 ? 70 : 28, i++)
                    g.DrawString("段落 " + i + " 长截图拼接 " + r.Next(100000, 999999) + " lorem ipsum", f, Brushes.Black, 130 + r.Next(3) * 20, y);
            }
            return b;
        }

        static void Stitching()
        {
            Console.WriteLine("Long screenshot");
            const int w = 700, h = 600;
            using (Bitmap page = Page(w, 3000))
            {
                // Plain page: result must equal the page exactly, including after scrolling back up.
                var st = new Stitcher(w, h);
                int[] ys = { 0, 0, 100, 220, 340, 300, 180, 340, 460, 700, 1000, 1003, 1300, 1650, 2000, 2350, 2400 };
                bool lost = false;
                foreach (int y in ys) if (st.Add(Frame(page, w, h, y, false)) == Feed.Lost) lost = true;
                Check(!lost && st.Rows == 3000, "plain page: " + st.Rows + " rows, expected 3000");
                using (Bitmap r = st.Result()) { r.Save(Path.Combine(dir, "6-long.png")); Check(Same(r, page, 0, 3000, 0), "pixel-identical to the page"); }

                // Fixed header, footer and scroll bar.
                st = new Stitcher(w, h); lost = false;
                for (int y = 0; y <= 2400; y += 150) if (st.Add(Frame(page, w, h, y, true)) == Feed.Lost) lost = true;
                Check(!lost && st.Rows == 3000, "fixed header/footer: " + st.Rows + " rows, expected 3000");
                using (Bitmap r = st.Result())
                {
                    r.Save(Path.Combine(dir, "7-long-chrome.png"));
                    Check(Same(r, page, 50, 2960, 24), "header and footer are not repeated in the middle");
                }


                // Too fast, then back: must recover instead of producing garbage.
                st = new Stitcher(w, h);
                st.Add(Frame(page, w, h, 0, false));
                Check(st.Add(Frame(page, w, h, 1500, false)) == Feed.Lost && st.Rows == h, "a jump without overlap is refused");
                Check(st.Add(Frame(page, w, h, 200, false)) == Feed.Added && st.Rows == 800, "scrolling back recovers");
            }
            using (Bitmap page = Page(2560, 3000))
            {
                var st = new Stitcher(2560, 1440); var live = new Thumb(384);
                var fs = new List<int[]>();
                for (int y = 0; y <= 1500; y += 60) fs.Add(Frame(page, 2560, 1440, y, false));
                st.Add(fs[0]); st.Add(fs[1]); live.Update(st);
                var sw = new System.Diagnostics.Stopwatch(); var pre = new System.Diagnostics.Stopwatch(); bool ok = true;
                for (int i = 2; i < fs.Count; i++) { sw.Start(); ok &= st.Add(fs[i]) == Feed.Added; sw.Stop(); pre.Start(); live.Update(st); pre.Stop(); }
                Console.WriteLine("        full screen: " + (sw.Elapsed.TotalMilliseconds / (fs.Count - 2)).ToString("0.0") + " ms to join a frame, " + (pre.Elapsed.TotalMilliseconds / (fs.Count - 2)).ToString("0.0") + " ms for the preview");
                Check(ok && st.Rows == 2940, "full 2560x1440 region");
            }
        }

        // Start in the middle and go up, down past the start, and up again.
        static void Upwards(Bitmap page)
        {
            const int w = 700, h = 600;
            int[] ys = { 1200, 1100, 960, 960, 800, 900, 1150, 1300, 1450, 1600, 1500, 1300, 1050, 830, 700, 560, 400, 230, 100, 0, 60, 0 };
            foreach (bool chrome in new[] { false, true })
            {
                var st = new Stitcher(w, h); var live = new Thumb(210); bool lost = false; int n = 0;
                foreach (int y in ys)
                {
                    if (st.Add(Frame(page, w, h, y, chrome)) == Feed.Lost) lost = true;
                    if (n++ % 3 != 1) live.Update(st);
                }
                live.Update(st);
                string what = chrome ? "up, fixed header/footer" : "up and down";
                Check(!lost && st.Rows == 2200 && st.Above == 1200, what + ": " + st.Rows + " rows, expected 2200");
                using (Bitmap r = st.Result())
                {
                    r.Save(Path.Combine(dir, chrome ? "7-long-up-chrome.png" : "6-long-up.png"));
                    Check(Same(r, page, chrome ? 50 : 0, chrome ? 2160 : 2200, chrome ? 24 : 0), what + ": identical to the page");
                    if (chrome) Check(r.GetPixel(300, 10).ToArgb() == Color.SteelBlue.ToArgb() && r.GetPixel(300, 2190).ToArgb() == Color.DarkSlateGray.ToArgb(), "header at the top, footer at the bottom, once each");
                }
                var fresh = new Thumb(210); fresh.Update(st);
                int diff = fresh.Rows == live.Rows ? 0 : 999999;
                for (int i = 0; diff < 999999 && i < fresh.Rows * 210; i++) if (fresh.Pix[i] != live.Pix[i]) diff++;
                Check(diff == 0, what + ": preview built step by step equals one built at once, " + diff + " differ");
                Check(Math.Abs(live.Focus - 90) < 3, "preview looks at the top, where the page is now: " + live.Focus);
            }
            var side = new Stitcher(AppW, AppH); int k = 0, p = 1500; bool bad = false;
            foreach (int step in new[] { 0, -90, -60, -100, -120, -40, -100, -150, -200, 120, -60, -60, -100, -180, -160, -200 })
            { p += step; if (side.Add(AppFrame(page, p, k++)) == Feed.Lost) bad = true; }
            int grown = 1500 - p;
            Check(!bad && side.Rows == AppH + grown, "side panes, upwards: " + side.Rows + " rows, expected " + (AppH + grown));
            using (Bitmap r = side.Result())
            {
                r.Save(Path.Combine(dir, "7-long-up-panes.png"));
                bool mid = true; int ink = 0;
                for (int y = 0; y < grown + AppH - 120; y++) for (int x = 0; x < R - L; x += 3) if (r.GetPixel(L + x, y + 40).ToArgb() != page.GetPixel(x, p + y).ToArgb()) mid = false;
                for (int y = 400; y < r.Height - 40; y++) { for (int x = 0; x < L - 1; x += 2) if (r.GetPixel(x, y).GetBrightness() < .95f) ink++; for (int x = R + 1; x < AppW; x += 2) if (r.GetPixel(x, y).GetBrightness() < .95f) ink++; }
                Check(mid && ink == 0, "middle identical, side entries once: stray pixels " + ink);
            }
        }

        // The page stands still but something on it changes; later it scrolls on.
        static void InPlace(Bitmap page)
        {
            const int w = 700, h = 600;
            Func<int, int, int[]> busy = delegate(int y, int tick)
            {
                int[] f = Frame(page, w, h, y, false);
                var noise = new Random(tick);
                for (int r = 200; r < 200 + 100; r++) for (int c = 500; c < 640; c++) f[r * w + c] = noise.Next(256) * 0x010101;
                return f;
            };
            var st = new Stitcher(w, h); int lost = 0;
            st.Add(Frame(page, w, h, 0, false));
            for (int i = 0; i < 5; i++) if (st.Add(busy(0, i)) == Feed.Lost) lost++;
            Check(lost == 0 && st.Rows == h, "something moving on a page that stands still is not taken for fast scrolling: " + lost);
            for (int y = 100; y <= 2400; y += 100) if (st.Add(Frame(page, w, h, y, false)) == Feed.Lost) lost++;
            Check(lost == 0 && st.Rows == 3000, "and scrolling on works: " + st.Rows + " rows");
            Check(st.Add(Frame(page, w, h, 900, false)) == Feed.Lost, "a real jump is still reported");
        }

        // An app window like Claude or a mail program: fixed title, side panes, input box; only the middle scrolls.
        const int AppW = 1100, AppH = 800, L = 220, R = 860;
        static int[] AppFrame(Bitmap page, int y, int tick)
        {
            using (var b = new Bitmap(AppW, AppH, PixelFormat.Format32bppRgb))
            {
                using (Graphics g = Graphics.FromImage(b))
                using (var f = new Font("Microsoft YaHei UI", 15, GraphicsUnit.Pixel))
                {
                    g.Clear(Color.White);
                    g.DrawImage(page, new Rectangle(L, 40, R - L, AppH - 120), new Rectangle(0, y, R - L, AppH - 120), GraphicsUnit.Pixel);
                    using (var side = new SolidBrush(Color.FromArgb(249, 249, 249))) g.FillRectangle(side, 0, 0, L, AppH);
                    g.FillRectangle(Brushes.LightGray, L - 1, 0, 1, AppH); g.FillRectangle(Brushes.LightGray, R, 0, 1, AppH);
                    for (int i = 0; i < 9; i++) g.DrawString("＋ 左侧条目 " + i, f, Brushes.Black, 14, 50 + i * 34);
                    for (int i = 0; i < 7; i++) g.DrawString("环境 " + i, f, Brushes.Black, R + 16, 50 + i * 40);
                    g.DrawString("账户", f, Brushes.Black, 14, AppH - 34);
                    g.FillEllipse(tick % 2 == 0 ? Brushes.SkyBlue : Brushes.LightGray, 180, AppH - 32, 14, 14);      // spinner
                    if (tick % 3 == 1) g.FillRectangle(Brushes.Gainsboro, 8, 82, 190, 28);                             // hover highlight
                    g.DrawRectangle(Pens.Gray, L + 20, AppH - 70, R - L - 40, 44); g.DrawString("输入框", f, Brushes.Gray, L + 36, AppH - 58);
                }
                BitmapData d = b.LockBits(new Rectangle(0, 0, AppW, AppH), ImageLockMode.ReadOnly, PixelFormat.Format32bppRgb);
                var o = new int[AppW * AppH];
                Marshal.Copy(d.Scan0, o, 0, o.Length); b.UnlockBits(d);
                return o;
            }
        }

        static void Panes(Bitmap page)
        {
            var st = new Stitcher(AppW, AppH);
            bool lost = false; int n = 0, y = 0;
            foreach (int step in new[] { 0, 90, 60, 100, 120, 40, 100, 100, 150, 200, -120, 60, 60, 100, 180, 160, 200 })
            { y += step; if (st.Add(AppFrame(page, y, n++)) == Feed.Lost) lost = true; }
            Check(!lost && st.Rows == AppH + y, "side panes: " + st.Rows + " rows, expected " + (AppH + y));
            var sw = System.Diagnostics.Stopwatch.StartNew();
            using (Bitmap r = st.Result())
            {
                Console.WriteLine("        composed in " + sw.ElapsedMilliseconds + " ms");
                r.Save(Path.Combine(dir, "7-long-panes.png"));
                bool mid = true;
                for (int py = 0; py < y + AppH - 120; py++) for (int x = 0; x < R - L; x += 3) if (r.GetPixel(L + x, py + 40).ToArgb() != page.GetPixel(x, py).ToArgb()) mid = false;
                Check(mid, "the scrolling middle is identical to the page");
                int leftInk = 0, rightInk = 0, account = 0;
                for (int py = 400; py < r.Height; py++)
                {
                    for (int x = 0; x < L - 1; x++) if (r.GetPixel(x, py).GetBrightness() < (py < r.Height - 40 ? .95f : .6f)) { if (py < r.Height - 40) leftInk++; else account++; }
                    for (int x = R + 1; x < AppW; x++) if (r.GetPixel(x, py).GetBrightness() < .95f) rightInk++;
                }
                Check(leftInk == 0 && rightInk == 0, "side entries appear once: stray pixels " + leftInk + " / " + rightInk);
                Check(account > 20, "the account line stays at the very bottom");
            }
        }

        static bool Same(Bitmap r, Bitmap page, int from, int to, int skipRight)
        {
            for (int y = from; y < to; y += 1)
                for (int x = 0; x < page.Width - skipRight; x += 3)
                    if (r.GetPixel(x, y).ToArgb() != page.GetPixel(x, y).ToArgb()) { Console.WriteLine("        first difference at " + x + "," + y); return false; }
            return true;
        }

        static void LongEditing()
        {
            Console.WriteLine("Editing a long picture");
            using (Bitmap page = Page(700, 3000))
            {
                var vs = new Rectangle(0, 0, 1400, 900); var region = new Rectangle(300, 60, 700, 600);
                var o = new Overlay(Desk(1400, 900), vs, null, new[] { vs }, page, region);
                o.Done = delegate(Outcome x, Bitmap b, Rectangle q) { got = x; img = b; at = q; };
                Click(o, "rect"); Drag(o, 400, 200, 600, 300);
                o.HandleKey(Keys.PageDown); o.HandleKey(Keys.PageDown);
                Check(o.scroll == 1080, "scrolls: " + o.scroll);
                Drag(o, 400, 200, 600, 300);
                Drag(o, 600, 250, 700, 250);
                Check(o.marks.Count == 2 && o.marks[1].Box().Right == 400, "a square can be stretched on a scrolled picture too: " + o.marks[1].Box());
                Shot(o, 1400, 900, "12-long-edit.png");
                o.HandleKey(Keys.End);
                Check(o.scroll == 2400, "End goes to the bottom: " + o.scroll);
                o.Down(new Point(500, 300), MouseButtons.Right, 1);
                Check(o.mode == Overlay.Mode.Ready, "right click does not throw the picture away");
                o.HandleKey(Keys.Enter);
                Check(got == Outcome.Copy && img.Size == page.Size, "whole picture returned: " + img.Size);
                Func<int, int, bool> red = delegate(int x, int y) { Color c = img.GetPixel(x, y); return c.R > 200 && c.G < 120; };
                Check(red(100, 190) && red(100, 1270), "marks sit where they were drawn, also after scrolling");
                o.Dispose();
            }
            Console.WriteLine("Preview placement");
            var mon = new Rectangle(0, 0, 2560, 1440); bool ok = true;
            foreach (var r in new[] { new Rectangle(795, 0, 1279, 1391), new Rectangle(1500, 100, 1050, 900), new Rectangle(100, 100, 300, 200), new Rectangle(0, 0, 2560, 1440), new Rectangle(0, 700, 2500, 700) })
            {
                Rectangle p = LongShot.PreviewFor(r, mon, 1);
                bool apart = !p.IntersectsWith(r), full = r.Width > 2300;
                Console.WriteLine("        " + r + " -> " + p);
                ok &= mon.Contains(p) && p.Width >= 150 && p.Height >= 150 && (apart || full);
            }
            Check(ok, "on screen, and beside the region whenever there is room");
            Check(LongShot.PreviewFor(new Rectangle(795, 0, 1279, 1391), mon, 1).X == 2084 && LongShot.PreviewFor(new Rectangle(795, 0, 1279, 1391), mon, 1).Width == 383, "same place and width as WeChat's");
        }

        static void Files()
        {
            Console.WriteLine("Saving");
            using (var b = new Bitmap(50, 40, PixelFormat.Format24bppRgb))
                foreach (string e in new[] { "png", "jpg", "bmp" })
                {
                    string f = Path.Combine(dir, "save-test." + e);
                    App.SaveImage(b, f);
                    using (Image i = Image.FromFile(f))
                        Check(i.Size == b.Size && i.RawFormat.Guid == (e == "png" ? ImageFormat.Png : e == "jpg" ? ImageFormat.Jpeg : ImageFormat.Bmp).Guid, e);
                    File.Delete(f);
                }
        }

        static void Speed()
        {
            Console.WriteLine("Speed at 2560x1440");
            var sw = System.Diagnostics.Stopwatch.StartNew();
            Overlay o = Open(2560, 1440);
            Console.WriteLine("        open " + sw.ElapsedMilliseconds + " ms");
            using (var ctx = new BufferedGraphicsContext { MaximumBuffer = new Size(2561, 1441) })
            using (var host = new Surface(2560, 1440))
            using (Graphics hg = Graphics.FromHdc(host.Hdc))
            using (BufferedGraphics bg = ctx.Allocate(hg, new Rectangle(0, 0, 2560, 1440)))
            {
                Graphics g = bg.Graphics;
                o.Render(g);
                sw.Restart();
                for (int i = 0; i < 40; i++) { o.MoveTo(new Point(500 + i, 500)); o.Render(g); bg.Render(); }
                double ms = sw.ElapsedMilliseconds / 40.0;
                Check(ms < 25, "one repaint takes " + ms + " ms");
            }
            o.Dispose();
        }
    }
}
