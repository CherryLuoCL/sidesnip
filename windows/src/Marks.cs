using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

namespace Sidesnip
{
    static class Theme
    {
        public static readonly Color Accent = Color.FromArgb(22, 119, 255);
        public static readonly Color Bar = Color.FromArgb(250, 250, 250);
        public static readonly Color Hover = Color.FromArgb(233, 233, 233);
        public static readonly Color Line = Color.FromArgb(224, 224, 224);
        public static readonly Color Ink = Color.FromArgb(76, 76, 76);
        public static readonly Color Faint = Color.FromArgb(163, 163, 163);
        public static readonly Color Red = Color.FromArgb(250, 81, 81);
        public static readonly Color[] Palette =
        {
            Color.FromArgb(250, 81, 81), Color.FromArgb(255, 195, 0), Color.FromArgb(7, 193, 96),
            Color.FromArgb(16, 174, 255), Color.FromArgb(100, 103, 239), Color.Black, Color.FromArgb(140, 140, 140), Color.White
        };
        public static readonly int[] Sizes = { 3, 5, 9 };

        public static GraphicsPath Round(RectangleF r, float rad)
        {
            var p = new GraphicsPath();
            float d = rad * 2;
            p.AddArc(r.X, r.Y, d, d, 180, 90);
            p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            p.CloseFigure();
            return p;
        }
    }

    enum Tool { None, Rect, Ellipse, Arrow, Pen, Mosaic, Text }

    /// <summary>One annotation. Coordinates are overlay client pixels.</summary>
    sealed class Mark
    {
        public Tool Tool;
        public Color Color;
        public int Size;          // 0..2
        public float Scale = 1;
        public List<Point> P = new List<Point>();
        public string Text;

        public float Width { get { return Theme.Sizes[Size] * Scale; } }
        public static float FontPx(int size, float scale) { return (new[] { 16, 22, 34 })[size] * scale; }
        public static Font MakeFont(int size, float scale)
        {
            return new Font("Microsoft YaHei UI", FontPx(size, scale), FontStyle.Regular, GraphicsUnit.Pixel);
        }
        public const TextFormatFlags TextFlags = TextFormatFlags.NoPadding | TextFormatFlags.NoPrefix | TextFormatFlags.TextBoxControl;

        /// <summary>Area of a mark that can be dragged after it was placed; empty for strokes and shapes.</summary>
        public Rectangle Grip()
        {
            Point c = P[0];
            switch (Tool)
            {
                case Tool.Text:
                    using (Font f = MakeFont(Size, Scale)) return new Rectangle(c, TextRenderer.MeasureText(Text, f, System.Drawing.Size.Empty, TextFlags));
                default: return Rectangle.Empty;
            }
        }

        public Rectangle Box()
        {
            Point a = P[0], b = P[P.Count - 1];
            return new Rectangle(Math.Min(a.X, b.X), Math.Min(a.Y, b.Y), Math.Abs(a.X - b.X), Math.Abs(a.Y - b.Y));
        }

        public Mark Clone() { var m = (Mark)MemberwiseClone(); m.P = new List<Point>(P); return m; }

        // ---------- stretching ----------

        /// <summary>Squares, circles and arrows can be pulled into another shape after they were drawn.</summary>
        public bool Stretchy { get { return P.Count == 2 && (Tool == Tool.Rect || Tool == Tool.Ellipse || Tool == Tool.Arrow); } }

        /// <summary>The points to pull at, each with its sides: 1 left, 2 right, 4 top, 8 bottom; for an arrow 16 tail, 32 tip.</summary>
        public IEnumerable<KeyValuePair<Point, int>> Handles()
        {
            if (Tool == Tool.Arrow)
            {
                yield return new KeyValuePair<Point, int>(P[0], 16);
                yield return new KeyValuePair<Point, int>(P[1], 32);
                yield break;
            }
            Rectangle b = Box();
            for (int i = 0; i < 3; i++)
                for (int j = 0; j < 3; j++)
                    if (i != 1 || j != 1)
                        yield return new KeyValuePair<Point, int>(new Point(b.X + b.Width * i / 2, b.Y + b.Height * j / 2), (i == 0 ? 1 : i == 2 ? 2 : 0) | (j == 0 ? 4 : j == 2 ? 8 : 0));
        }

        /// <summary>Which sides follow when this point is pulled; 0 if it is not on the shape. Handles only count while they are shown.</summary>
        public int Sides(Point p, bool handles)
        {
            float tol = Math.Max(5 * Scale, Width / 2 + 3 * Scale);
            if (handles || Tool == Tool.Arrow)
                foreach (KeyValuePair<Point, int> h in Handles())
                    if (Math.Abs(p.X - h.Key.X) <= 7 * Scale && Math.Abs(p.Y - h.Key.Y) <= 7 * Scale) return h.Value;
            Rectangle b = Box();
            if (Tool == Tool.Rect)
            {
                if (p.X < b.Left - tol || p.X > b.Right + tol || p.Y < b.Top - tol || p.Y > b.Bottom + tol) return 0;
                int m = 0;
                if (Math.Abs(p.X - b.Left) <= tol) m |= 1; else if (Math.Abs(p.X - b.Right) <= tol) m |= 2;
                if (Math.Abs(p.Y - b.Top) <= tol) m |= 4; else if (Math.Abs(p.Y - b.Bottom) <= tol) m |= 8;
                return m;
            }
            if (Tool == Tool.Ellipse)
            {
                double rx = Math.Max(1, b.Width / 2.0), ry = Math.Max(1, b.Height / 2.0), dx = p.X - b.X - b.Width / 2.0, dy = p.Y - b.Y - b.Height / 2.0;
                double u = dx / rx, v = dy / ry, k = Math.Sqrt(u * u + v * v);
                if (k < 1e-6 || Math.Abs(k - 1) / k * Math.Sqrt(dx * dx + dy * dy) > tol) return 0;
                u /= k; v /= k;                                  // on a slant two sides follow, near an axis only one
                return (u < -.38 ? 1 : u > .38 ? 2 : 0) | (v < -.38 ? 4 : v > .38 ? 8 : 0);
            }
            return 0;
        }

        /// <summary>This shape with the given sides moved.</summary>
        public Mark Stretched(int sides, int dx, int dy)
        {
            Mark m = Clone();
            if (sides >= 16) { int i = sides == 16 ? 0 : 1; m.P[i] = new Point(P[i].X + dx, P[i].Y + dy); return m; }
            Rectangle b = Box();
            int l = b.Left, t = b.Top, r = b.Right, o = b.Bottom;
            if ((sides & 1) != 0) l += dx;
            if ((sides & 2) != 0) r += dx;
            if ((sides & 4) != 0) t += dy;
            if ((sides & 8) != 0) o += dy;
            m.P[0] = new Point(l, t); m.P[1] = new Point(r, o);
            return m;
        }

        public bool Worth()
        {
            if (Tool == Tool.Rect || Tool == Tool.Ellipse || Tool == Tool.Arrow)
            {
                Rectangle b = Box();
                return b.Width + b.Height > 4;
            }
            return true;
        }

        public void Draw(Graphics g, Brush mosaic)
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            switch (Tool)
            {
                case Tool.Rect:
                    using (var pen = new Pen(Color, Width)) { pen.LineJoin = LineJoin.Round; g.DrawRectangle(pen, Box()); }
                    break;
                case Tool.Ellipse:
                    using (var pen = new Pen(Color, Width)) g.DrawEllipse(pen, Box());
                    break;
                case Tool.Arrow: Arrow(g); break;
                case Tool.Pen:
                    using (var b = new SolidBrush(Color)) Stroke(g, b, Width);
                    break;
                case Tool.Mosaic:
                    g.SmoothingMode = SmoothingMode.None;
                    Stroke(g, mosaic, Width * 5);
                    break;
                case Tool.Text:
                    using (Font f = MakeFont(Size, Scale))
                        TextRenderer.DrawText(g, Text, f, P[0], Color, TextFlags);
                    break;
            }
        }

        void Stroke(Graphics g, Brush brush, float width)
        {
            if (P.Count == 1) { g.FillEllipse(brush, P[0].X - width / 2, P[0].Y - width / 2, width, width); return; }
            using (var pen = new Pen(brush, width))
            {
                pen.StartCap = pen.EndCap = LineCap.Round; pen.LineJoin = LineJoin.Round;
                g.DrawLines(pen, P.ToArray());
            }
        }

        void Arrow(Graphics g)
        {
            PointF a = P[0], b = P[P.Count - 1];
            float dx = b.X - a.X, dy = b.Y - a.Y, len = (float)Math.Sqrt(dx * dx + dy * dy);
            if (len < 1) return;
            float ux = dx / len, uy = dy / len, nx = -uy, ny = ux;
            float head = Math.Min(len * 0.6f, Width * 3 + 8 * Scale), hw = head * 0.52f, sw = hw * 0.45f;
            PointF m = new PointF(b.X - ux * head, b.Y - uy * head);
            PointF k = new PointF(b.X - ux * head * 0.85f, b.Y - uy * head * 0.85f);
            using (var br = new SolidBrush(Color))
                g.FillPolygon(br, new[]
                {
                    new PointF(a.X + nx * Scale * .6f, a.Y + ny * Scale * .6f), new PointF(k.X + nx * sw, k.Y + ny * sw),
                    new PointF(m.X + nx * hw, m.Y + ny * hw), b, new PointF(m.X - nx * hw, m.Y - ny * hw),
                    new PointF(k.X - nx * sw, k.Y - ny * sw), new PointF(a.X - nx * Scale * .6f, a.Y - ny * Scale * .6f)
                });
        }
    }
}
