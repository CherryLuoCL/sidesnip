import CoreGraphics

/// Toolbar icons as line drawings, 18 units wide around (0, 0). Expects a context with y pointing down.
enum Icons {
    static func draw(_ g: CGContext, _ id: String, at c: CGPoint, scale: CGFloat, color: CGColor) {
        g.saveGState()
        defer { g.restoreGState() }
        // The outer edge of the 18-unit box sits exactly on a pixel border, so outlines have no grey fringe.
        func snap(_ v: CGFloat) -> CGFloat { ((v - 9) * scale).rounded() / scale + 9 }
        g.translateBy(x: snap(c.x), y: snap(c.y))
        g.setStrokeColor(color)
        g.setFillColor(color)
        g.setLineWidth(1.5)
        g.setLineCap(.round)
        g.setLineJoin(.round)

        func line(_ v: CGFloat...) {
            g.move(to: CGPoint(x: v[0], y: v[1]))
            for i in stride(from: 2, to: v.count, by: 2) { g.addLine(to: CGPoint(x: v[i], y: v[i + 1])) }
            g.strokePath()
        }
        func box() { g.addPath(Theme.round(CGRect(x: -8.25, y: -8.25, width: 16.5, height: 16.5), 1.6)); g.strokePath() }

        switch id {
        case "rect": box()
        case "ellipse": g.strokeEllipse(in: CGRect(x: -9.25, y: -9.25, width: 18.5, height: 18.5))
        case "arrow":
            line(-6.5, 6.5, 6.25, -6.25)
            line(-3, -6.25, 6.25, -6.25, 6.25, 3)
        case "pen":
            g.move(to: CGPoint(x: -7.8, y: 7.8))
            g.addLine(to: CGPoint(x: -6.6, y: 3.6))
            g.addLine(to: CGPoint(x: 4.4, y: -7.4))
            g.addCurve(to: CGPoint(x: 7.4, y: -4.4), control1: CGPoint(x: 5.6, y: -8.6), control2: CGPoint(x: 8.6, y: -5.6))
            g.addLine(to: CGPoint(x: -3.6, y: 6.6))
            g.closePath()
            g.strokePath()
            line(2.4, -5.4, 5.4, -2.4)
        case "mosaic":
            box()
            for i in 0..<5 { for j in 0..<5 where (i + j) % 2 == 0 {
                g.fill(CGRect(x: -5.5 + CGFloat(i) * 2.2, y: -5.5 + CGFloat(j) * 2.2, width: 2.2, height: 2.2))
            } }
        case "text":
            box()
            line(-4, -3.75, 4, -3.75)
            line(0, -3.75, 0, 4.4)
        case "long":
            for j in [CGFloat(-1), 1] {
                line(-7.25, j * 6, -7.25, j * 8.4, -6.4, j * 9.25, 6.4, j * 9.25, 7.25, j * 8.4, 7.25, j * 6)
                line(-7.25, j * 1.4, -7.25, j * 3.2)
                line(7.25, j * 1.4, 7.25, j * 3.2)
                g.addLines(between: [CGPoint(x: -2.8, y: j * 2.6), CGPoint(x: 2.8, y: j * 2.6), CGPoint(x: 0, y: j * 6)])
                g.closePath()
                g.fillPath()
            }
            line(0, -3, 0, 3)
        case "undo":
            g.move(to: CGPoint(x: -7.4, y: 6.25))
            g.addLine(to: CGPoint(x: 2.55, y: 6.25))
            g.addArc(center: CGPoint(x: 2.55, y: 1.5), radius: 4.75, startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: true)
            g.addLine(to: CGPoint(x: -7.2, y: -3.25))
            g.strokePath()
            line(-3.6, -7, -7.4, -3.25, -3.6, 0.5)
        case "save":
            line(-3.6, -6.25, -6.4, -6.25, -7.25, -5.4, -7.25, 7.4, -6.4, 8.25, 6.4, 8.25, 7.25, 7.4, 7.25, -5.4, 6.4, -6.25, 3.6, -6.25)
            line(0, -9.6, 0, 3.4)
            line(-3.4, 0.2, 0, 3.6, 3.4, 0.2)
        case "edit":
            line(0.8, -7.25, -7.25, -7.25, -7.25, 7.25, 7.25, 7.25, 7.25, -1.6)
            line(-2.6, 2, 6.6, -6.8)
        case "cancel":
            line(-5.6, -5.6, 5.6, 5.6)
            line(5.6, -5.6, -5.6, 5.6)
        case "ok":
            g.setLineWidth(1.8)
            line(-8, 0.4, -2.4, 5.6, 7.8, -5.4)
        default: assertionFailure("no icon \(id)")
        }
    }
}
