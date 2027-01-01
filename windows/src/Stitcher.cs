using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Threading.Tasks;

namespace Sidesnip
{
    enum Feed { First, Same, Added, Moved, Lost, Full }

    /// <summary>
    /// Joins successive captures of one scrolling region into a tall image. Finds how far the content moved
    /// between two frames, down or up, so the picture grows at either end. Parts that do not scroll (title, input box, side panes) appear once in the result.
    /// Not thread-safe: one thread feeds it and reads from it.
    /// </summary>
    sealed class Stitcher
    {
        public const int MaxRows = 30000;
        const int K = 8, Best = 16;
        public readonly int W, H;
        readonly int usable;
        int[] acc, last, first;
        readonly long[] still, moved, noise;     // per column: rows proving that it is fixed / that it scrolls / neither (e.g. a hover highlight)
        readonly int[] bg; readonly bool[] bgKnown;
        int top, lo, hi, lastShift, room, span;           // top: where the last frame sits; room: spare rows in acc above the picture
        public int Rows { get; private set; }
        /// <summary>Rows that were added above the first frame.</summary>
        public int Above { get; private set; }
        public int Top { get { return top; } }

        public Stitcher(int width, int height)
        {
            W = width; H = height;
            still = new long[W]; moved = new long[W]; noise = new long[W]; bg = new int[W]; bgKnown = new bool[W];
            usable = W > 240 ? W - 24 : W;       // leave a scroll bar at the right edge out of the comparison
            hi = usable;
        }

        static bool Eq(int a, int b) { return ((a ^ b) & 0xFFFFFF) == 0; }

        public Feed Add(int[] f)
        {
            if (last == null)
            {
                acc = new int[W * H * 3];
                Array.Copy(f, acc, W * H);
                last = (int[])f.Clone(); first = (int[])f.Clone();
                Rows = H;
                return Feed.First;
            }
            int t = 0, e = H;
            while (t < H && SameRow(f, t)) t++;
            if (t == H) return Feed.Same;
            while (e > t && SameRow(f, e - 1)) e--;

            int d = FindShift(f, t, e);
            if (d == 0) return InPlace(f, t, e) ? Feed.Same : Feed.Lost;      // lost: keep the old reference frame, so scrolling back recovers
            int up = Math.Max(0, -(top + d)), down = Math.Max(0, top + d + H - Rows);
            if (Rows + up + down > MaxRows) return Feed.Full;
            top += d + up; lastShift = d;
            Vote(f, t, e, d, 1);
            // Something moving in a side pane (a spinner, say) hides that the rows beside it are a fixed title or foot.
            // Now that the panes are known, look again without them.
            int t2 = t, e2 = e;
            while (t2 < e2 && SameRow(f, t2)) t2++;
            while (e2 > t2 && SameRow(f, e2 - 1)) e2--;
            if (e2 > t2 && (t2 != t || e2 != e)) { Vote(f, t, e, d, -1); t = t2; e = e2; Vote(f, t, e, d, 1); }
            span = e - t;
            Array.Copy(f, last, f.Length);
            if (up + down == 0) return Feed.Moved;            // re-visiting a part we already have

            Reserve(up, down);
            Rows += up + down; Above += up;
            // Growing down leaves out the fixed title (rows above t), growing up the fixed foot (rows from e on):
            // each is already stored once, at its own end of the picture.
            int from = down > 0 ? t : 0, to = down > 0 ? H : e;
            Array.Copy(f, from * W, acc, (room + top + from) * W, (to - from) * W);
            return Feed.Added;
        }

        /// <summary>
        /// Not scrolled, but something on the page changed: an animation, a picture that finished loading, a highlight.
        /// That covers clearly fewer rows than scrolling does, and there is content around it that stayed where it was.
        /// </summary>
        bool InPlace(int[] f, int t, int e)
        {
            if ((e - t) * 2 > (span > 0 ? span : H)) return false;
            int stayed = 0, step = Math.Max(1, (hi - lo) / 220);
            for (int r = 1; r < H && stayed < 12; r++)
            {
                if (r == t) r = e;
                if (r >= H) break;
                for (int i = r * W + lo, end = r * W + hi; i < end; i += step)
                    if (Math.Abs(Lum(f[i]) - Lum(f[i - W])) > 20) { stayed++; break; }
            }
            if (stayed < 12) return false;
            Array.Copy(f, last, f.Length);
            // Further scrolling writes these rows again anyway; at an end of the picture they are written now.
            if (top + H == Rows) Array.Copy(f, t * W, acc, (room + top + t) * W, (H - t) * W);
            else if (top == 0) Array.Copy(f, 0, acc, room * W, e * W);
            return true;
        }

        /// <summary>Makes space at one end. Takes some extra, so that not every frame copies the whole picture.</summary>
        void Reserve(int up, int down)
        {
            int have = acc.Length / W, before = room, after = have - room - Rows;
            if (up > before) before = Math.Min(MaxRows - Rows, up + Math.Min(Rows, 4000));
            if (down > after) after = Math.Min(MaxRows - Rows, down + Math.Min(Rows, 4000));
            if (before != room || after != have - room - Rows)
            {
                var n = new int[(before + Rows + after) * W];
                Array.Copy(acc, room * W, n, before * W, Rows * W);
                acc = n; room = before;
            }
            room -= up;
        }

        bool SameRow(int[] f, int r)
        {
            for (int i = r * W + lo, end = r * W + hi; i < end; i++) if (!Eq(f[i], last[i])) return false;
            return true;
        }

        static int Lum(int c) { return ((c >> 16 & 255) * 2 + (c >> 8 & 255) * 5 + (c & 255)) >> 3; }

        /// <summary>Splits the rows among a few processor cores.</summary>
        internal static void Bands(int rows, Action<int, int> work)
        {
            int parts = Math.Min(Math.Min(6, Environment.ProcessorCount), rows / 64);
            if (parts < 2) { work(0, rows); return; }
            Parallel.For(0, parts, delegate(int i) { work((int)((long)rows * i / parts), (int)((long)rows * (i + 1) / parts)); });
        }

        int FindShift(int[] f, int t, int e)
        {
            int m = e - t, max = m - Math.Max(24, m / 8);
            if (max < 1) return 0;

            // Sample columns, and drop those that did not change at all.
            int step = Math.Max(1, (hi - lo) / 220), all = (hi - lo + step - 1) / step;
            var diff = new int[all];
            for (int r = t; r < e; r += 2)
                for (int i = 0, p = r * W + lo; i < all; i++, p += step) if (!Eq(f[p], last[p])) diff[i]++;
            var cols = new List<int>();
            for (int i = 0; i < all; i++) if (diff[i] > 0) cols.Add(i);
            int n = cols.Count;
            if (n < 4) return 0;

            int[] a = new int[m * n], b = new int[m * n], fa = new int[m * K], fb = new int[m * K], still0 = new int[n];
            Bands(m, delegate(int r0, int r1)
            {
                var own = new int[n];
                for (int r = r0; r < r1; r++)
                    for (int i = 0; i < n; i++)
                    {
                        int p = (r + t) * W + lo + cols[i] * step, x = Lum(f[p]), y = Lum(last[p]), k = r * K + i * K / n;
                        a[r * n + i] = x; b[r * n + i] = y;
                        fa[k] += x; fb[k] += y;
                        if (Math.Abs(x - y) > 20) own[i]++;
                    }
                lock (still0) for (int i = 0; i < n; i++) still0[i] += own[i];
            });

            // Coarse pass on row summaries, giving up on a shift as soon as it is worse than the best few.
            var cost = new double[Best]; var cand = new int[Best]; int have = 0;
            // Scrolling hardly changes speed between two frames, so start at the last shift and go outwards from there.
            int skip = Math.Max(1, m / 350), reach = max + Math.Abs(lastShift);
            for (int j = 0; j <= 2 * reach; j++)
            {
                int d = lastShift + (j + 1) / 2 * ((j & 1) == 1 ? 1 : -1);
                if (d == 0 || Math.Abs(d) > max) continue;
                int r0 = Math.Max(0, -d), r1 = Math.Min(m, m - d), n0 = (r1 - r0 + skip - 1) / skip;
                double worst = have < Best ? double.MaxValue : cost[Best - 1] * n0;
                long s = 0;
                for (int r = r0; r < r1 && s < worst; r += skip)
                    for (int i = r * K, q = (r + d) * K, end = i + K; i < end; i++, q++) { int v = fa[i] - fb[q]; s += v < 0 ? -v : v; }
                if (s >= worst) continue;
                double c = (double)s / n0;
                int at = have < Best ? have++ : Best - 1;
                while (at > 0 && cost[at - 1] > c) { cost[at] = cost[at - 1]; cand[at] = cand[at - 1]; at--; }
                cost[at] = c; cand[at] = d;
            }

            // Exact check. A column that fits better without any shift belongs to a side pane and has no say.
            int best = 0; double bestRatio = 0.25;
            var bad = new int[n]; var info = new int[n];
            for (int c = 0; c < have; c++)
            {
                int d = cand[c], r0 = Math.Max(1, 1 - d), r1 = Math.Min(m, m - d);
                Array.Clear(bad, 0, n); Array.Clear(info, 0, n);
                for (int r = r0; r < r1; r++)
                {
                    int p = r * n, q = (r + d) * n;
                    for (int i = 0; i < n; i++, p++, q++)
                    {
                        if (Math.Abs(a[p] - b[q]) > 20) bad[i]++;
                        if (Math.Abs(a[p] - a[p - n]) > 20 || Math.Abs(b[q] - b[q - n]) > 20) info[i]++;
                    }
                }
                int wrong = 0, seen = 0, total = 0;
                for (int i = 0; i < n; i++)
                {
                    total += info[i];
                    if ((long)still0[i] * (r1 - r0) < (long)bad[i] * m) continue;
                    wrong += bad[i]; seen += info[i];
                }
                if (seen < 60 || seen * 10 < total) continue;      // blank overlap proves nothing
                double ratio = (double)wrong / seen;
                if (ratio < bestRatio) { bestRatio = ratio; best = d; }
                if (ratio < 0.01) break;
            }
            return best;
        }

        // ---------- fixed side panes ----------

        void Vote(int[] f, int t, int e, int d, int w)
        {
            int from = Math.Max(t, t - d), n = Math.Min(e, e - d) - from, step = Math.Max(2, n / 300);
            Parallel.For(0, 1 + (W - 1) / 512, delegate(int part)          // by columns, so no two threads write the same counter
            {
                int c0 = part * 512, c1 = Math.Min(W, c0 + 512);
                for (int r = from; r < from + n; r += step)
                    for (int c = c0, a = r * W + c0, b = (r + d) * W + c0; c < c1; c++, a++, b++)
                    {
                        bool here = Eq(f[a], last[a]), there = Eq(f[a], last[b]);
                        if (here && !there) still[c] += w; else if (there && !here) moved[c] += w; else if (!here) noise[c] += w;
                    }
            });
            lo = Pane(false);
            hi = Math.Min(usable, W - Pane(true));
        }

        /// <summary>Width of the pane at one side that does not scroll; 0 if there is none.</summary>
        int Pane(bool fromRight)
        {
            long sum = 0, best = 0; int width = 0;
            for (int i = 0; i < W; i++)
            {
                int c = fromRight ? W - 1 - i : i;
                sum += still[c] - moved[c];
                if (sum > best) { best = sum; width = i + 1; }
            }
            if (best < 200 || width >= W * 0.8) return 0;
            // Take in what flickers right beside it, up to the first column that really scrolls.
            for (int i = width; i < W * 0.8; i++)
            {
                int c = fromRight ? W - 1 - i : i;
                if (moved[c] > still[c] + 2 * noise[c]) break;     // a highlight that vanishes looks like movement, one that appears like noise
                if (noise[c] > 0) width = i + 1;
            }
            return width;
        }

        /// <summary>How the panes are shown: their upper part (Cut rows) at the top, the rest at the very bottom, background between.</summary>
        public struct Layout
        {
            public int Left, Right, CutL, CutR;
            public bool Same(Layout o) { return Left == o.Left && Right == o.Right && CutL == o.CutL && CutR == o.CutR; }
        }

        public Layout Arrange()
        {
            var l = new Layout();
            if (Rows <= H) return l;
            l.Left = Pane(false); l.Right = Pane(true);
            if (l.Left + l.Right >= W) return new Layout();
            if (l.Left + l.Right == 0) return l;
            // Rows at the bottom of the middle part that never changed, such as an input box.
            int foot = 0;
            for (; foot < H / 2; foot++)
            {
                bool same = true;
                for (int c = (H - 1 - foot) * W + l.Left, end = (H - foot) * W - l.Right; c < end && same; c++) same = Eq(first[c], last[c]);
                if (!same) break;
            }
            l.CutL = Cut(0, l.Left, H - foot);
            l.CutR = Cut(W - l.Right, W, H - foot);
            return l;
        }

        int Cut(int c0, int c1, int at)
        {
            if (c0 == c1) return H;
            for (int c = c0; c < c1; c++) if (!bgKnown[c]) { bg[c] = MostCommon(c); bgKnown[c] = true; }
            for (int r = at; r > at - Math.Min(160, at / 2); r--)          // split between two entries, not through one
                if (Blank(r - 1, c0, c1) && (r >= H || Blank(r, c0, c1))) return r;
            return at;
        }

        bool Blank(int r, int c0, int c1)
        {
            for (int c = c0; c < c1; c++) if (!Eq(first[r * W + c], bg[c])) return false;
            return true;
        }

        readonly Dictionary<int, int> count = new Dictionary<int, int>();
        int MostCommon(int c)
        {
            count.Clear();
            int best = 0, color = 0;
            for (int r = 0; r < H; r++)
            {
                int v = first[r * W + c], k;
                count.TryGetValue(v, out k);
                count[v] = ++k;
                if (k > best) { best = k; color = v; }
            }
            return color;
        }

        /// <summary>One finished row of the result.</summary>
        public void Row(int r, int[] dst, Layout l)
        {
            Array.Copy(acc, (room + r) * W, dst, 0, W);
            if (l.Left > 0) PaneRow(r, dst, 0, l.Left, l.CutL);
            if (l.Right > 0) PaneRow(r, dst, W - l.Right, l.Right, l.CutR);
        }

        void PaneRow(int r, int[] dst, int c0, int n, int cut)
        {
            int src = r < cut ? r : r >= Rows - (H - cut) ? r - Rows + H : -1;
            if (src >= 0) Array.Copy(first, src * W + c0, dst, c0, n); else Array.Copy(bg, c0, dst, c0, n);
        }

        public unsafe Bitmap Result()
        {
            Layout l = Arrange();
            var row = new int[W];
            var b = new Bitmap(W, Rows, PixelFormat.Format24bppRgb);
            b.SetResolution(96, 96);
            BitmapData d = b.LockBits(new Rectangle(0, 0, W, Rows), ImageLockMode.WriteOnly, PixelFormat.Format24bppRgb);
            for (int r = 0; r < Rows; r++)
            {
                Row(r, row, l);
                byte* o = (byte*)d.Scan0 + (long)r * d.Stride;
                for (int c = 0; c < W; c++, o += 3) { int v = row[c]; o[0] = (byte)v; o[1] = (byte)(v >> 8); o[2] = (byte)(v >> 16); }
            }
            b.UnlockBits(d);
            return b;
        }
    }

    /// <summary>
    /// Small live copy of the long image. Only the parts that changed are scaled again. Its rows are counted from
    /// the top of the first frame, so what is already there stays valid when the picture grows upwards.
    /// </summary>
    sealed class Thumb
    {
        public readonly int W;
        public readonly object Gate = new object();
        public int[] Pix = new int[0];
        public int Rows, Focus;               // Focus: thumbnail row at the middle of what is on screen now
        int first, above, below; Stitcher.Layout shown;

        public Thumb(int width) { W = width; }

        static int Div(long a, int b) { return (int)(a >= 0 ? a / b : -((-a + b - 1) / b)); }

        public void Update(Stitcher st)
        {
            Stitcher.Layout l = st.Arrange();
            int up = st.Above, down = st.Rows - up;                  // extent above and below the first frame's top
            int k0 = Div(-(long)up * W, st.W), k1 = Math.Max(k0 + 1, Div((long)down * W, st.W));
            bool all = Rows == 0 || !l.Same(shown);
            int[] head = null, tail = null; int headTo = k0, tailFrom = k1;
            if (all) { tailFrom = k0; tail = Scale(st, l, k0, k1); }
            else
            {
                if (up > above) { headTo = Math.Min(k1, Div((long)(st.H - above) * W, st.W) + 1); head = Scale(st, l, k0, headTo); }
                if (down > below) { tailFrom = Math.Max(k0, Div((long)(below - st.H) * W, st.W) - 1); tail = Scale(st, l, tailFrom, k1); }
            }
            lock (Gate)
            {
                int rows = k1 - k0, shift = all ? 0 : first - k0;    // old rows move down by what was put above them
                if (Pix.Length < rows * W || shift > 0)
                {
                    int[] n = Pix.Length < rows * W ? new int[rows * W * 2] : Pix;
                    Array.Copy(Pix, 0, n, shift * W, Math.Min(Rows, rows - shift) * W);
                    Pix = n;
                }
                if (head != null) Array.Copy(head, 0, Pix, 0, head.Length);
                if (tail != null) Array.Copy(tail, 0, Pix, (tailFrom - k0) * W, tail.Length);
                Rows = rows; first = k0;
                Focus = (int)((st.Top + st.H / 2L) * W / st.W);
            }
            above = up; below = down; shown = l;
        }

        int[] Scale(Stitcher st, Stitcher.Layout l, int from, int to)
        {
            var part = new int[(to - from) * W];
            var map = new int[st.W];
            for (int c = 0; c < st.W; c++) map[c] = (int)((long)c * W / st.W);
            Stitcher.Bands(to - from, delegate(int a, int b)
            {
                var src = new int[st.W];
                int[] R = new int[W], G = new int[W], B = new int[W], N = new int[W];
                for (int k = from + a; k < from + b; k++)
                {
                    Array.Clear(R, 0, W); Array.Clear(G, 0, W); Array.Clear(B, 0, W); Array.Clear(N, 0, W);
                    int r0 = Math.Max(0, Math.Min(st.Rows - 1, Div((long)k * st.W, W) + st.Above));
                    int r1 = Math.Min(st.Rows, Math.Max(r0 + 1, Div((long)(k + 1) * st.W, W) + st.Above));
                    for (int r = r0; r < r1; r++)
                    {
                        st.Row(r, src, l);
                        for (int c = 0; c < src.Length; c++) { int v = src[c], x = map[c]; R[x] += v >> 16 & 255; G[x] += v >> 8 & 255; B[x] += v & 255; N[x]++; }
                    }
                    for (int x = 0; x < W; x++) if (N[x] > 0) part[(k - from) * W + x] = 255 << 24 | R[x] / N[x] << 16 | G[x] / N[x] << 8 | B[x] / N[x];
                }
            });
            return part;
        }
    }
}
