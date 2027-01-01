using System;
using System.Drawing;
using System.Drawing.Drawing2D;

namespace Sidesnip
{
    /// <summary>Toolbar icons as line drawings, about 18 units wide around (0, 0), so they stay sharp at any scaling.</summary>
    static class Icons
    {
        static PointF[] P(params float[] v)
        {
            var p = new PointF[v.Length / 2];
            for (int i = 0; i < p.Length; i++) p[i] = new PointF(v[2 * i], v[2 * i + 1]);
            return p;
        }

        static void Box(Graphics g, Pen pen, float x, float y, float w, float h, float r)
        {
            using (GraphicsPath p = Theme.Round(new RectangleF(x, y, w, h), r)) g.DrawPath(pen, p);
        }

        public static void Draw(Graphics g, string id, float cx, float cy, float scale, Color c)
        {
            GraphicsState st = g.Save();
            g.PixelOffsetMode = PixelOffsetMode.Half;
            // (The 0.1 makes up for where GDI+ takes its samples.)
            // Put the outer edge of the 18-unit box exactly on a pixel border: the outline is then one solid pixel, not two grey ones.
            g.TranslateTransform((float)Math.Round(cx - 9 * scale) + 9 * scale - 0.1f, (float)Math.Round(cy - 9 * scale) + 9 * scale - 0.1f);
            g.ScaleTransform(scale, scale);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            // Slightly over 1.5: GDI+ draws pens up to 1.5 wide as hairlines.
            using (var pen = new Pen(c, 1.504f) { StartCap = LineCap.Round, EndCap = LineCap.Round, LineJoin = LineJoin.Round })
            using (var br = new SolidBrush(c))
                switch (id)
                {
                    case "rect": Box(g, pen, -8.246f, -8.246f, 16.492f, 16.492f, 1.6f); break;
                    case "ellipse": g.DrawEllipse(pen, -9.25f, -9.25f, 18.5f, 18.5f); break;
                    case "arrow":
                        g.DrawLine(pen, -6.5f, 6.5f, 6.25f, -6.25f);
                        g.DrawLines(pen, P(-3f, -6.25f, 6.25f, -6.25f, 6.25f, 3f));
                        break;
                    case "pen":
                        using (var p = new GraphicsPath())
                        {
                            p.AddLines(P(-7.8f, 7.8f, -6.6f, 3.6f, 4.4f, -7.4f));
                            p.AddBezier(4.4f, -7.4f, 5.6f, -8.6f, 8.6f, -5.6f, 7.4f, -4.4f);
                            p.AddLines(P(7.4f, -4.4f, -3.6f, 6.6f));
                            p.CloseFigure();
                            g.DrawPath(pen, p);
                        }
                        g.DrawLine(pen, 2.4f, -5.4f, 5.4f, -2.4f);
                        break;
                    case "mosaic":
                        Box(g, pen, -8.246f, -8.246f, 16.492f, 16.492f, 1.6f);
                        for (int i = 0; i < 5; i++)
                            for (int j = 0; j < 5; j++)
                                if ((i + j) % 2 == 0) g.FillRectangle(br, -5.5f + i * 2.2f, -5.5f + j * 2.2f, 2.2f, 2.2f);
                        break;
                    case "text":
                        Box(g, pen, -8.246f, -8.246f, 16.492f, 16.492f, 1.6f);
                        g.DrawLine(pen, -4, -3.75f, 4, -3.75f); g.DrawLine(pen, 0, -3.75f, 0, 4.4f);
                        break;
                    case "long":
                        for (int j = -1; j <= 1; j += 2)
                        {
                            g.DrawLines(pen, P(-7.25f, j * 6, -7.25f, j * 8.4f, -6.4f, j * 9.25f, 6.4f, j * 9.25f, 7.25f, j * 8.4f, 7.25f, j * 6));
                            g.DrawLine(pen, -7.25f, j * 1.4f, -7.25f, j * 3.2f); g.DrawLine(pen, 7.25f, j * 1.4f, 7.25f, j * 3.2f);
                            g.FillPolygon(br, P(-2.8f, j * 2.6f, 2.8f, j * 2.6f, 0, j * 6));
                        }
                        g.DrawLine(pen, 0, -3, 0, 3);
                        break;
                    case "undo":
                        using (var p = new GraphicsPath())
                        {
                            p.AddLine(-7.4f, 6.25f, 2.6f, 6.25f);
                            p.AddArc(-2.2f, -3.25f, 9.5f, 9.5f, 90, -180);
                            p.AddLine(2.6f, -3.25f, -7.2f, -3.25f);
                            g.DrawPath(pen, p);
                        }
                        g.DrawLines(pen, P(-3.6f, -7f, -7.4f, -3.25f, -3.6f, 0.5f));
                        break;
                    case "save":
                        g.DrawLines(pen, P(-3.6f, -6.25f, -6.4f, -6.25f, -7.25f, -5.4f, -7.25f, 7.4f, -6.4f, 8.25f, 6.4f, 8.25f, 7.25f, 7.4f, 7.25f, -5.4f, 6.4f, -6.25f, 3.6f, -6.25f));
                        g.DrawLine(pen, 0, -9.6f, 0, 3.4f); g.DrawLines(pen, P(-3.4f, 0.2f, 0, 3.6f, 3.4f, 0.2f));
                        break;
                    case "edit":
                        g.DrawLines(pen, P(0.8f, -7.25f, -7.25f, -7.25f, -7.25f, 7.25f, 7.25f, 7.25f, 7.25f, -1.6f));
                        g.DrawLine(pen, -2.6f, 2, 6.6f, -6.8f);
                        break;
                    case "cancel": g.DrawLine(pen, -5.6f, -5.6f, 5.6f, 5.6f); g.DrawLine(pen, 5.6f, -5.6f, -5.6f, 5.6f); break;
                    case "ok": pen.Width = 1.8f; g.DrawLines(pen, P(-8, 0.4f, -2.4f, 5.6f, 7.8f, -5.4f)); break;
                }
            g.Restore(st);
        }
    }
}
