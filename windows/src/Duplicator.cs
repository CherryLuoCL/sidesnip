using System;
using System.Collections.Generic;
using System.Drawing;
using System.Runtime.InteropServices;

namespace Sidesnip
{
    /// <summary>
    /// Reads one screen region through DXGI desktop duplication: the graphics card hands over every new screen image,
    /// so it keeps up with 144 Hz where BitBlt needs about 20 ms per picture. Use from one thread at a time.
    /// With HDR switched on the images hold linear light, with ordinary white well above 1; Matches() finds out how far
    /// above by comparing with an ordinary capture, and from then on Grab() returns the same colours as that.
    /// </summary>
    sealed class Duplicator : IDisposable
    {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct OutputDesc { [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Name; public Native.RECT R; public int Attached, Rotation; public IntPtr Monitor; }
        [StructLayout(LayoutKind.Sequential)]
        struct FrameInfo { public long Present, Mouse; public int Frames, Coalesced, Masked, X, Y, Visible, Meta, Shape; }
        [StructLayout(LayoutKind.Sequential)]
        struct TexDesc { public int W, H, Mips, Array, Format, Samples, Quality, Usage, Bind, Cpu, Misc; }
        [StructLayout(LayoutKind.Sequential)]
        struct Mapped { public IntPtr Data; public int Pitch, Depth; }
        [StructLayout(LayoutKind.Sequential)]
        struct Box { public int L, T, Front, R, B, Back; }

        [DllImport("dxgi.dll")] static extern int CreateDXGIFactory1(ref Guid iid, out IntPtr factory);
        [DllImport("d3d11.dll")]
        static extern int D3D11CreateDevice(IntPtr adapter, int type, IntPtr software, int flags, IntPtr levels, int n, int sdk, out IntPtr device, out int level, out IntPtr context);
        [DllImport("msvcrt.dll", CallingConvention = CallingConvention.Cdecl)] static extern IntPtr memcpy(IntPtr dst, IntPtr src, IntPtr n);

        delegate int EnumFn(IntPtr self, int i, out IntPtr o);
        delegate int DescFn(IntPtr self, out OutputDesc d);
        delegate int DuplicateFn(IntPtr self, IntPtr device, out IntPtr dup);
        delegate int Duplicate1Fn(IntPtr self, IntPtr device, int flags, int n, int[] formats, out IntPtr dup);
        delegate void TexDescFn(IntPtr self, out TexDesc d);
        delegate int AcquireFn(IntPtr self, int ms, out FrameInfo info, out IntPtr resource);
        delegate int ReleaseFrameFn(IntPtr self);
        delegate int TextureFn(IntPtr self, ref TexDesc d, IntPtr init, out IntPtr tex);
        delegate int MapFn(IntPtr self, IntPtr res, int sub, int type, int flags, out Mapped m);
        delegate void UnmapFn(IntPtr self, IntPtr res, int sub);
        delegate void CopyFn(IntPtr self, IntPtr dst, int sub, int x, int y, int z, IntPtr src, int srcSub, ref Box box);

        static T Method<T>(IntPtr obj, int slot) where T : class
        {
            return (T)(object)Marshal.GetDelegateForFunctionPointer(Marshal.ReadIntPtr(Marshal.ReadIntPtr(obj), slot * IntPtr.Size), typeof(T));
        }

        static void Free(ref IntPtr p) { if (p != IntPtr.Zero) Marshal.Release(p); p = IntPtr.Zero; }

        IntPtr device, context, dup, staging;
        AcquireFn acquire; ReleaseFrameFn release; MapFn map; UnmapFn unmap; CopyFn copy;
        Box box;
        bool linear; ushort[] half; readonly byte[] tone = new byte[65536]; double white;
        static Guid Texture2D = new Guid("6f15aaf2-d208-4e89-9ab4-489535d34f9c");

        Duplicator() { }

        /// <summary>Null when this is not possible, e.g. a region across two monitors, a rotated screen or a remote session.</summary>
        public static Duplicator TryCreate(Rectangle region)
        {
            Guid fid = new Guid("770aae78-f26f-4dba-a829-253c83d1b387"), oid = new Guid("00cddea8-939b-4b83-a340-a685226666cc");
            IntPtr factory;
            try { if (CreateDXGIFactory1(ref fid, out factory) != 0) return null; }
            catch (DllNotFoundException) { return null; }
            Duplicator found = null;
            IntPtr adapter;
            for (int a = 0; found == null && Method<EnumFn>(factory, 12)(factory, a, out adapter) == 0; a++)
            {
                IntPtr output;
                for (int o = 0; found == null && Method<EnumFn>(adapter, 7)(adapter, o, out output) == 0; o++)
                {
                    OutputDesc d; IntPtr output1;
                    if (Method<DescFn>(output, 7)(output, out d) == 0 && d.Attached != 0 && d.Rotation <= 1 && d.R.ToRectangle().Contains(region)
                        && Marshal.QueryInterface(output, ref oid, out output1) == 0)
                    {
                        var x = new Duplicator();
                        region.Offset(-d.R.L, -d.R.T);
                        if (x.Start(adapter, output1, region)) found = x; else x.Dispose();
                        region.Offset(d.R.L, d.R.T);
                        Free(ref output1);
                    }
                    Free(ref output);
                }
                Free(ref adapter);
            }
            Free(ref factory);
            return found;
        }

        bool Start(IntPtr adapter, IntPtr output, Rectangle r)
        {
            int level;
            if (D3D11CreateDevice(adapter, 0, IntPtr.Zero, 0x20, IntPtr.Zero, 0, 7, out device, out level, out context) != 0) return false;
            Guid id5 = new Guid("80a07424-ab52-42eb-833c-0c42fd282d98"); IntPtr output5;
            if (Marshal.QueryInterface(output, ref id5, out output5) == 0)      // Windows 10 1703 and later: can hand out HDR images
            {
                if (Method<Duplicate1Fn>(output5, 26)(output5, device, 0, 2, new[] { 10, 87 }, out dup) != 0) dup = IntPtr.Zero;
                Free(ref output5);
            }
            if (dup == IntPtr.Zero && Method<DuplicateFn>(output, 22)(output, device, out dup) != 0) return false;
            box = new Box { L = r.Left, T = r.Top, R = r.Right, B = r.Bottom, Back = 1 };
            acquire = Method<AcquireFn>(dup, 8); release = Method<ReleaseFrameFn>(dup, 14);
            map = Method<MapFn>(context, 14); unmap = Method<UnmapFn>(context, 15); copy = Method<CopyFn>(context, 46);
            return true;
        }

        /// <summary>Waits for the next screen image. False if nothing was drawn in that time.</summary>
        public unsafe bool Grab(int[] dst, int ms)
        {
            FrameInfo info; IntPtr res;
            int hr = acquire(dup, ms, out info, out res);
            if (hr == unchecked((int)0x887A0027)) return false;                  // timeout
            if (hr != 0) throw new COMException("Desktop duplication", hr);      // e.g. the screen mode changed
            try
            {
                if (info.Present == 0) return false;                             // only the pointer moved
                IntPtr tex;
                if (Marshal.QueryInterface(res, ref Texture2D, out tex) != 0) return false;
                if (staging == IntPtr.Zero)
                {
                    TexDesc t; Method<TexDescFn>(tex, 10)(tex, out t);
                    linear = t.Format == 10;
                    if (!linear && t.Format != 87) { Free(ref tex); throw new COMException("Unexpected screen format " + t.Format); }
                    t = new TexDesc { W = box.R - box.L, H = box.B - box.T, Mips = 1, Array = 1, Format = t.Format, Samples = 1, Usage = 3, Cpu = 0x20000 };
                    hr = Method<TextureFn>(device, 5)(device, ref t, IntPtr.Zero, out staging);
                    if (hr != 0) { Free(ref tex); throw new COMException("Texture", hr); }
                }
                copy(context, staging, 0, 0, 0, 0, tex, 0, ref box);
                Free(ref tex);
                Mapped m;
                hr = map(context, staging, 0, 1, 0, out m);
                if (hr != 0) throw new COMException("Map", hr);
                int w = box.R - box.L, h = box.B - box.T;
                if (linear && white == 0)                                        // not known yet how to turn it into colours
                {
                    half = new ushort[w * h * 4];
                    fixed (ushort* q = half) for (int y = 0; y < h; y++) memcpy((IntPtr)(q + (long)y * w * 4), (IntPtr)((byte*)m.Data + (long)y * m.Pitch), (IntPtr)(w * 8));
                }
                else if (linear)
                    Stitcher.Bands(h, delegate(int a, int b)
                    {
                        fixed (int* d = dst) fixed (byte* t = tone)
                            for (int y = a; y < b; y++)
                            {
                                ushort* s = (ushort*)((byte*)m.Data + (long)y * m.Pitch); int* o = d + (long)y * w;
                                for (int x = 0; x < w; x++, s += 4) o[x] = t[s[0]] << 16 | t[s[1]] << 8 | t[s[2]];
                            }
                    });
                else fixed (int* d = dst) for (int y = 0; y < h; y++) memcpy((IntPtr)(d + (long)y * w), (IntPtr)((byte*)m.Data + (long)y * m.Pitch), (IntPtr)(w * 4));
                unmap(context, staging, 0);
                return true;
            }
            finally { Free(ref res); release(dup); }
        }

        static double FromHalf(int h)
        {
            int e = h >> 10 & 31, f = h & 1023;
            double v = e == 0 ? f / 16777216.0 : e == 31 ? 65504 : (1024 + f) * Math.Pow(2, e - 25);
            return h >= 32768 ? -v : v;
        }

        static double ToLinear(int c) { double v = c / 255.0; return v <= 0.04045 ? v / 12.92 : Math.Pow((v + 0.055) / 1.055, 2.4); }

        void SetWhite(double w)
        {
            white = w;
            for (int i = 0; i < 65536; i++)
            {
                double v = Math.Max(0, Math.Min(1, FromHalf(i) / w));
                tone[i] = (byte)(255 * (v <= 0.0031308 ? v * 12.92 : 1.055 * Math.Pow(v, 1 / 2.4) - 0.055) + 0.5);
            }
        }

        /// <summary>Compares the image just grabbed with an ordinary capture of the same moment. On true, f holds the right colours.</summary>
        public bool Matches(int[] f, Surface ordinary)
        {
            if (linear && white == 0)
            {
                var k = new List<double>();
                for (int i = 0; i < f.Length; i += 37)
                {
                    int c = ordinary.At(i);
                    for (int j = 0; j < 3; j++) { int v = c >> 16 - 8 * j & 255; if (v > 64) k.Add(FromHalf(half[i * 4 + j]) / ToLinear(v)); }
                }
                if (k.Count < 100) return false;                                 // all dark
                k.Sort();
                double w = k[k.Count / 2];
                if (w < 0.2 || w > 100) return false;
                SetWhite(w);
                for (int i = 0; i < f.Length; i++) f[i] = tone[half[4 * i]] << 16 | tone[half[4 * i + 1]] << 8 | tone[half[4 * i + 2]];
                half = null;
            }
            int off = 0, n = 0, midOff = 0, mid = 0;
            for (int i = 0; i < f.Length; i += 37, n++)
            {
                int a = ordinary.At(i), b = f[i], far = 0; bool m = false;
                for (int j = 0; j < 24; j += 8) { int v = a >> j & 255; far = Math.Max(far, Math.Abs(v - (b >> j & 255))); m |= v > 15 && v < 240; }
                if (m) mid++;
                if (far > 1) { off++; if (m) midOff++; }
            }
            // The middle tones count separately: a mostly white page would look right with any brightness.
            if (off * 50 < n && midOff * 10 <= mid) return true;
            white = 0;
            return false;
        }

        public void Dispose() { Free(ref staging); Free(ref dup); Free(ref context); Free(ref device); }
    }
}
