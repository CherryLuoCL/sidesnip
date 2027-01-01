using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace Sidesnip
{
    /// <summary>Checks that need real windows. Shows a few windows for some seconds; the pointer is not moved and the clipboard is restored.</summary>
    static class Live
    {
        [DllImport("user32.dll")] static extern void mouse_event(uint f, int x, int y, uint d, IntPtr e);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string c, string t);
        [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
        [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Native.POINT p);

        sealed class PageForm : Form
        {
            public Bitmap Page; public int Y;
            public PageForm() { DoubleBuffered = true; FormBorderStyle = FormBorderStyle.None; TopMost = true; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual; Bounds = new Rectangle(300, 200, 700, 600); }
            protected override void OnPaint(PaintEventArgs e) { e.Graphics.DrawImage(Page, new Rectangle(0, 0, 700, 600), new Rectangle(0, Y, 700, 600), GraphicsUnit.Pixel); }
        }

        [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, IntPtr e);

        static int failed;
        static void Check(bool ok, string s) { Console.WriteLine((ok ? "  ok    " : "  FAIL  ") + s); if (!ok) failed++; }
        static void Side() { mouse_event(0x80, 0, 0, 2, IntPtr.Zero); mouse_event(0x100, 0, 0, 2, IntPtr.Zero); }
        static IntPtr P(int x, int y) { return (IntPtr)((y << 16) | x); }
        static void Snap(Form f, string file) { using (var b = new Bitmap(f.Width, f.Height)) { f.DrawToBitmap(b, new Rectangle(Point.Empty, f.Size)); b.Save(file); } }

        [STAThread]
        static int Main(string[] a)
        {
            Console.OutputEncoding = System.Text.Encoding.UTF8;
            Application.EnableVisualStyles();
            var keep = new DataObject(); int kept = 0;
            IDataObject old = Clipboard.GetDataObject();
            foreach (string f in old.GetFormats(false)) try { object v = old.GetData(f, false); if (v != null) { keep.SetData(f, false, v); kept++; } } catch (ExternalException) { }
            var form = new PageForm { Page = Tests.Page(700, 3000) };
            form.Shown += async delegate
            {
                try { await Run(form, a[0], a[1]); }
                catch (Exception e) { Console.WriteLine(e); failed++; }
                if (kept > 0) Clipboard.SetDataObject(keep, true, 10, 50); else Clipboard.Clear();
                Application.Exit();
            };
            Application.Run(form);
            Console.WriteLine(failed == 0 ? "ALL PASSED" : failed + " FAILED");
            return failed;
        }

        static async Task Run(PageForm form, string exe, string dir)
        {
            await Task.Delay(300);
            await Scroll(form, dir, "down", 0, 2400);
            await Scroll(form, dir, "up", 2400, 0);
            await Scroll(form, dir, "both", 1200, 400, 2400, 0);
            await Jumps(form);

            Console.WriteLine("Shortcut, pressed for real");
            int presses = 0;
            using (var k = new HotKey(delegate { presses++; }))
            {
                Check(k.Set(Keys.Control | Keys.Alt | Keys.Shift | Keys.F24), "registered");
                byte[] keys = { 0x11, 0x12, 0x10, 0x87 };                         // Ctrl, Alt, Shift, F24
                for (int i = 0; i < 4; i++) keybd_event(keys[i], 0, 0, IntPtr.Zero);
                for (int i = 3; i >= 0; i--) keybd_event(keys[i], 0, 2, IntPtr.Zero);
                await Task.Delay(200);
                Check(presses == 1, "answered once: " + presses);
            }

            Console.WriteLine("Side button while a context menu is open");
            using (Process p = Process.Start(exe, "--quiet"))
            {
                await Task.Delay(900);
                var menu = new ContextMenuStrip { BackColor = Color.Magenta };
                for (int i = 0; i < 6; i++) menu.Items.Add("菜单项 " + i);
                menu.Show(new Point(500, 300)); await Task.Delay(300);
                Side(); await Task.Delay(500);
                IntPtr h = FindWindow(null, "Sidesnip 截图");
                Check(h != IntPtr.Zero, "overlay opened");
                PostMessage(h, 0x201, (IntPtr)1, P(450, 280)); PostMessage(h, 0x200, (IntPtr)1, P(700, 450)); PostMessage(h, 0x202, IntPtr.Zero, P(700, 450));
                await Task.Delay(250); Side(); await Task.Delay(600);
                using (Image im = Clipboard.GetImage())
                {
                    int pink = 0;
                    if (im != null) using (var b = new Bitmap(im)) for (int y = 0; y < b.Height; y += 3) for (int x = 0; x < b.Width; x += 3) { Color c = b.GetPixel(x, y); if (c.R > 240 && c.G < 20 && c.B > 240) pink++; }
                    Check(pink > 200, "the open menu is in the copied picture: " + pink + " samples");
                }
                menu.Close();
                p.Kill();
            }
        }

        /// <summary>A program without smooth scrolling: 120 px at a time, a fast spin of the wheel.</summary>
        static async Task Jumps(PageForm form)
        {
            Console.WriteLine("Jumps of 120 px every 8 ms, five times down and up");
            int[] tall = new int[5], lost = new int[5];
            for (int k = 0; k < 5; k++)
            {
                int from = k % 2 == 0 ? 0 : 2400, dir = k % 2 == 0 ? 120 : -120;
                form.Y = from; form.Refresh(); await Task.Delay(100);
                bool finished = false; Bitmap res = null;
                var ls = new LongShot(form.Bounds, Screen.PrimaryScreen.Bounds, 1) { Done = delegate(Bitmap b, LongEnd how) { res = b; finished = true; } };
                ls.Show(); await Task.Delay(300);
                var clock = Stopwatch.StartNew();
                for (int i = 1; i <= 20; i++) { form.Y = from + i * dir; form.Refresh(); while (clock.Elapsed.TotalMilliseconds < i * 8) System.Threading.Thread.Sleep(0); }
                await Task.Delay(100); ls.Finish(LongEnd.Copy);
                while (!finished) await Task.Delay(10);
                tall[k] = res.Height; lost[k] = ls.Lost; res.Dispose();
            }
            Check(tall.All(x => x == 3000), "all complete: " + string.Join(" ", tall) + ", lost " + string.Join(" ", lost));
        }

        /// <summary>Scrolls through the given positions like hard spins of the wheel, 0.5 ms per pixel, eased.</summary>
        static async Task Scroll(PageForm form, string dir, string name, params int[] stops)
        {
            Console.WriteLine("Long screenshot over a real scrolling window: " + name);
            form.Y = stops[0]; form.Refresh(); await Task.Delay(100);
            Bitmap res = null; bool finished = false;
            var ls = new LongShot(form.Bounds, Screen.PrimaryScreen.Bounds, 1) { Done = delegate(Bitmap b, LongEnd how) { res = b; finished = true; } };
            ls.Show();
            await Task.Delay(300);
            Native.POINT mid; mid.X = 600; mid.Y = 500;
            Check(WindowFromPoint(mid) == form.Handle, "wheel and clicks reach the window underneath");
            long worst = 0; int steps = 0;
            for (int i = 1; i < stops.Length; i++)
            {
                int a = stops[i - 1], z = stops[i]; double ms = Math.Abs(z - a) / 2.0;
                var clock = Stopwatch.StartNew(); long prev = 0;
                while (form.Y != z)
                {
                    double x = Math.Min(1, clock.ElapsedMilliseconds / ms);
                    form.Y = a + (int)((z - a) * x * x * (3 - 2 * x)); form.Refresh(); steps++;
                    long now = clock.ElapsedMilliseconds; worst = Math.Max(worst, now - prev); prev = now;
                    await Task.Delay(1);
                }
            }
            Console.WriteLine("        page drew " + steps + " steps, longest gap " + worst + " ms; captured " + ls.Captured + " frames (" + (ls.Fast ? "graphics card" : "BitBlt") + "), lost " + ls.Lost + ", "
                + ls.GrabMs / Math.Max(1.0, ls.Captured) + " ms per grab, " + ls.JoinMs / Math.Max(1.0, ls.Joined) + " ms per join");
            await Task.Delay(120);
            Check(ls.preview.Thumb.Rows * 700 / ls.preview.Thumb.W > 2900, "preview has caught up 0.1 s after scrolling stops");
            Snap(ls, Path.Combine(dir, "8-long-bar.png")); Snap(ls.preview, Path.Combine(dir, "8-long-preview-" + name + ".png"));
            ls.Finish(LongEnd.Copy);
            for (int i = 0; i < 100 && !finished; i++) await Task.Delay(20);
            Check(res != null && res.Height == 3000, "3000 px page joined: " + (res == null ? 0 : res.Height));
            bool same = true;
            for (int y = 0; same && y < Math.Min(3000, res.Height); y += 2) for (int x = 0; x < 700; x += 7) if (res.GetPixel(x, y).ToArgb() != form.Page.GetPixel(x, y).ToArgb()) { same = false; Console.WriteLine("        differs at " + x + "," + y); break; }
            Check(same, "identical to the page, so buttons, dimming and preview are not in the picture");
        }
    }
}
