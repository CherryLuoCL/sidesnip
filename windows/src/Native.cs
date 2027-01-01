using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text;

namespace Sidesnip
{
    static class Native
    {
        [StructLayout(LayoutKind.Sequential)]
        public struct POINT { public int X, Y; }

        [StructLayout(LayoutKind.Sequential)]
        public struct RECT
        {
            public int L, T, R, B;
            public Rectangle ToRectangle() { return Rectangle.FromLTRB(L, T, R, B); }
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct MSG { public IntPtr hwnd; public uint message; public IntPtr wParam, lParam; public uint time; public POINT pt; }

        [StructLayout(LayoutKind.Sequential)]
        public struct MSLLHOOKSTRUCT { public POINT pt; public uint mouseData, flags, time; public IntPtr extra; }

        [StructLayout(LayoutKind.Sequential)]
        public struct BITMAPINFOHEADER
        {
            public int biSize, biWidth, biHeight;
            public short biPlanes, biBitCount;
            public int biCompression, biSizeImage, biXPelsPerMeter, biYPelsPerMeter, biClrUsed, biClrImportant;
        }

        public delegate IntPtr HookProc(int code, IntPtr wParam, IntPtr lParam);
        public delegate bool EnumProc(IntPtr hwnd, IntPtr lParam);

        [DllImport("user32.dll", SetLastError = true)] public static extern IntPtr SetWindowsHookEx(int id, HookProc proc, IntPtr mod, uint thread);
        [DllImport("user32.dll")] public static extern bool UnhookWindowsHookEx(IntPtr hook);
        [DllImport("user32.dll")] public static extern IntPtr CallNextHookEx(IntPtr hook, int code, IntPtr wParam, IntPtr lParam);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr GetModuleHandle(string name);
        [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
        [DllImport("user32.dll")] public static extern int GetMessage(out MSG msg, IntPtr hwnd, uint min, uint max);
        [DllImport("user32.dll")] public static extern IntPtr DispatchMessage(ref MSG msg);
        [DllImport("user32.dll")] public static extern bool PostThreadMessage(uint thread, uint msg, IntPtr w, IntPtr l);
        [DllImport("user32.dll")] public static extern IntPtr SetTimer(IntPtr hwnd, IntPtr id, uint ms, IntPtr proc);

        [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr hwnd);
        [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr hwnd, IntPtr hdc);
        [DllImport("gdi32.dll")] public static extern IntPtr CreateCompatibleDC(IntPtr hdc);
        [DllImport("gdi32.dll")] public static extern bool DeleteDC(IntPtr hdc);
        [DllImport("gdi32.dll")] public static extern IntPtr SelectObject(IntPtr hdc, IntPtr obj);
        [DllImport("gdi32.dll")] public static extern bool DeleteObject(IntPtr obj);
        [DllImport("gdi32.dll")] public static extern bool GdiFlush();
        [DllImport("gdi32.dll", SetLastError = true)]
        public static extern IntPtr CreateDIBSection(IntPtr hdc, ref BITMAPINFOHEADER bmi, uint usage, out IntPtr bits, IntPtr section, uint offset);
        [DllImport("gdi32.dll", SetLastError = true)]
        public static extern bool BitBlt(IntPtr dst, int x, int y, int w, int h, IntPtr src, int sx, int sy, int rop);
        public const int SRCCOPY = 0x00CC0020;

        [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc proc, IntPtr l);
        [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr parent, EnumProc proc, IntPtr l);
        [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
        [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hwnd);
        [DllImport("dwmapi.dll")] public static extern int DwmFlush();
        [DllImport("user32.dll")] public static extern bool RegisterHotKey(IntPtr hwnd, int id, uint mods, uint key);
        [DllImport("user32.dll")] public static extern bool UnregisterHotKey(IntPtr hwnd, int id);
        [DllImport("user32.dll", EntryPoint = "MapVirtualKeyW")] public static extern uint MapVirtualKey(uint code, uint type);
        [DllImport("msvcrt.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int memcmp(IntPtr a, int[] b, IntPtr n);
        [DllImport("user32.dll")] public static extern bool IsHungAppWindow(IntPtr hwnd);
        [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out RECT r);
        [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr hwnd, int index);
        [DllImport("user32.dll")] public static extern bool GetLayeredWindowAttributes(IntPtr hwnd, out uint key, out byte alpha, out uint flags);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr hwnd, StringBuilder sb, int max);
        [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr hwnd, int attr, out RECT r, int size);
        [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr hwnd, int attr, out int v, int size);

        [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int v, int size);

        [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
        [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr hwnd);
        [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
        [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool attach);
        [DllImport("user32.dll")] public static extern bool SetWindowDisplayAffinity(IntPtr hwnd, uint affinity);
        [DllImport("user32.dll")] public static extern IntPtr MonitorFromPoint(POINT pt, uint flags);
        [DllImport("shcore.dll")] public static extern int GetDpiForMonitor(IntPtr mon, int type, out uint x, out uint y);
        [DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr icon);

        /// <summary>Scale factor (1.0 = 100 %) of the monitor under a screen point.</summary>
        public static float ScaleAt(Point p)
        {
            try
            {
                POINT q; q.X = p.X; q.Y = p.Y;
                uint x, y;
                if (GetDpiForMonitor(MonitorFromPoint(q, 2), 0, out x, out y) == 0) return x / 96f;
            }
            catch (DllNotFoundException) { }
            return 1f;
        }

        public static bool ForceForeground(IntPtr h)
        {
            IntPtr fg = GetForegroundWindow();
            if (fg == h) return true;
            SetForegroundWindow(h);
            if (GetForegroundWindow() == h) return true;
            if (fg == IntPtr.Zero || IsHungAppWindow(fg)) return false;
            uint pid;
            uint other = GetWindowThreadProcessId(fg, out pid), me = GetCurrentThreadId();
            if (other == 0 || other == me) return false;
            AttachThreadInput(me, other, true);
            try { BringWindowToTop(h); SetForegroundWindow(h); }
            finally { AttachThreadInput(me, other, false); }
            return GetForegroundWindow() == h;
        }
    }

    /// <summary>A 32-bit image that both GDI (fast blits) and GDI+ (drawing) can use without copying.</summary>
    sealed class Surface : IDisposable
    {
        public readonly int W, H;
        public readonly IntPtr Hdc, Bits;
        public readonly Bitmap Bmp;
        readonly IntPtr hbmp, old;
        bool disposed;

        public Surface(int w, int h)
        {
            W = w; H = h;
            var bi = new Native.BITMAPINFOHEADER();
            bi.biSize = Marshal.SizeOf(typeof(Native.BITMAPINFOHEADER));
            bi.biWidth = w; bi.biHeight = -h; bi.biPlanes = 1; bi.biBitCount = 32;
            Hdc = Native.CreateCompatibleDC(IntPtr.Zero);
            hbmp = Native.CreateDIBSection(Hdc, ref bi, 0, out Bits, IntPtr.Zero, 0);
            if (hbmp == IntPtr.Zero) { Native.DeleteDC(Hdc); throw new OutOfMemoryException("无法创建截图缓冲区"); }
            old = Native.SelectObject(Hdc, hbmp);
            Bmp = new Bitmap(w, h, w * 4, PixelFormat.Format32bppRgb, Bits);
            Bmp.SetResolution(96, 96);
        }

        /// <summary>Copy a screen rectangle into this surface.</summary>
        public void Grab(Rectangle screen)
        {
            IntPtr dc = Native.GetDC(IntPtr.Zero);
            try
            {
                if (!Native.BitBlt(Hdc, 0, 0, W, H, dc, screen.X, screen.Y, Native.SRCCOPY))
                    throw new InvalidOperationException("读取屏幕失败（错误 " + Marshal.GetLastWin32Error() + "）");
                Native.GdiFlush();
            }
            finally { Native.ReleaseDC(IntPtr.Zero, dc); }
        }

        public static Surface Capture(Rectangle screen)
        {
            var s = new Surface(screen.Width, screen.Height);
            try { s.Grab(screen); }
            catch { s.Dispose(); throw; }
            return s;
        }

        public static unsafe bool Same(int[] a, int[] b) { fixed (int* p = a) return Native.memcmp((IntPtr)p, b, (IntPtr)(a.Length * 4L)) == 0; }

        public unsafe int At(int i) { return ((int*)Bits)[i]; }

        public void CopyFrom(Surface src)
        {
            Native.BitBlt(Hdc, 0, 0, W, H, src.Hdc, 0, 0, Native.SRCCOPY);
            Native.GdiFlush();
        }

        /// <summary>Independent 24-bit copy: no alpha channel, so no app pastes it as transparent.</summary>
        public Bitmap Crop(Rectangle r)
        {
            Native.GdiFlush();
            var b = new Bitmap(r.Width, r.Height, PixelFormat.Format24bppRgb);
            b.SetResolution(96, 96);
            using (Graphics g = Graphics.FromImage(b))
            {
                g.InterpolationMode = InterpolationMode.NearestNeighbor;
                g.PixelOffsetMode = PixelOffsetMode.Half;
                g.DrawImage(Bmp, new Rectangle(0, 0, r.Width, r.Height), r, GraphicsUnit.Pixel);
            }
            return b;
        }

        public unsafe Color Pixel(int x, int y)
        {
            if (x < 0 || y < 0 || x >= W || y >= H) return Color.Black;
            return Color.FromArgb(((int*)Bits)[y * W + x] | unchecked((int)0xFF000000));
        }

        /// <summary>Pixelated copy, used as the "paint" of the mosaic brush.</summary>
        public unsafe Surface Pixelate(int block)
        {
            var d = new Surface(W, H);
            byte* s = (byte*)Bits; int* o = (int*)d.Bits;
            for (int by = 0; by < H; by += block)
                for (int bx = 0; bx < W; bx += block)
                {
                    int ex = Math.Min(W, bx + block), ey = Math.Min(H, by + block), n = (ex - bx) * (ey - by);
                    int r = 0, g = 0, b = 0;
                    for (int y = by; y < ey; y++)
                    {
                        byte* p = s + (y * W + bx) * 4;
                        for (int x = bx; x < ex; x++, p += 4) { b += p[0]; g += p[1]; r += p[2]; }
                    }
                    int c = (255 << 24) | ((r / n) << 16) | ((g / n) << 8) | (b / n);
                    for (int y = by; y < ey; y++)
                        for (int x = bx; x < ex; x++) o[y * W + x] = c;
                }
            return d;
        }

        public void Dispose()
        {
            if (disposed) return;
            disposed = true;
            Bmp.Dispose();
            Native.SelectObject(Hdc, old);
            Native.DeleteObject(hbmp);
            Native.DeleteDC(Hdc);
        }
    }

    sealed class WinNode
    {
        public Rectangle R;
        public bool Desktop;
        public List<Rectangle> Children = new List<Rectangle>();
    }

    /// <summary>Snapshot of the window layout, so hovering can suggest a window or a panel in it.</summary>
    static class WindowFinder
    {
        public static List<WinNode> Snapshot()
        {
            var list = new List<WinNode>();
            Native.EnumWindows(delegate(IntPtr h, IntPtr l)
            {
                if (!Native.IsWindowVisible(h) || Native.IsIconic(h)) return true;
                int cloaked;
                if (Native.DwmGetWindowAttribute(h, 14, out cloaked, 4) == 0 && cloaked != 0) return true;
                int ex = Native.GetWindowLong(h, -20);
                if ((ex & 0x20) != 0) return true;                       // click-through overlay
                uint key, flags; byte alpha;
                if ((ex & 0x80000) != 0 && Native.GetLayeredWindowAttributes(h, out key, out alpha, out flags)
                    && (flags & 2) != 0 && alpha == 0) return true;      // invisible layered window
                Native.RECT r;
                if (Native.DwmGetWindowAttribute(h, 9, out r, 16) != 0 && !Native.GetWindowRect(h, out r)) return true;
                Rectangle b = r.ToRectangle();
                if (b.Width < 10 || b.Height < 10) return true;
                var sb = new StringBuilder(64);
                Native.GetClassName(h, sb, 64);
                string cls = sb.ToString();
                var node = new WinNode { R = b, Desktop = cls == "Progman" || cls == "WorkerW" };
                if (!node.Desktop)
                    Native.EnumChildWindows(h, delegate(IntPtr c, IntPtr l2)
                    {
                        Native.RECT cr;
                        if (Native.IsWindowVisible(c) && Native.GetWindowRect(c, out cr))
                        {
                            Rectangle q = Rectangle.Intersect(cr.ToRectangle(), b);
                            if (q.Width >= 24 && q.Height >= 16) node.Children.Add(q);
                        }
                        return true;
                    }, IntPtr.Zero);
                list.Add(node);
                return true;
            }, IntPtr.Zero);
            return list;
        }

        /// <summary>Best rectangle under a screen point; the whole monitor when over the desktop.</summary>
        public static Rectangle At(List<WinNode> wins, Point p, Rectangle monitor)
        {
            foreach (WinNode n in wins)
            {
                if (!n.R.Contains(p)) continue;
                if (n.Desktop) return monitor;
                Rectangle best = n.R;
                foreach (Rectangle c in n.Children)
                    if (c.Contains(p) && (long)c.Width * c.Height < (long)best.Width * best.Height) best = c;
                return best;
            }
            return monitor;
        }
    }
}
