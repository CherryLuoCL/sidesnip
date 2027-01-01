import AppKit

/// A long page running through a viewfinder, in blue on white.
enum Logo {
    /// The app icon. The margin is what macOS leaves around its icons; on Windows they fill the square.
    static func icon(_ g: CGContext, _ size: CGFloat, margin: CGFloat = 100) {
        g.saveGState()
        defer { g.restoreGState() }
        g.translateBy(x: 0, y: size)                                    // drawn on 1024 x 1024 with y pointing down
        g.scaleBy(x: size / 1024, y: -size / 1024)
        let small = size <= 40                                         // fewer and thicker parts; on Windows the page is 4 of 16 pixels wide, so its edges stay sharp
        let tile = squircle(CGPoint(x: 512, y: 512), 512 - margin)

        g.saveGState()
        if margin > 50 { g.setShadow(offset: CGSize(width: 0, height: -12 * size / 1024), blur: 28 * size / 1024, color: Theme.rgb(11, 42, 91, 0.28)) }
        g.setFillColor(Theme.white)
        g.addPath(tile); g.fillPath()
        g.restoreGState()
        fill(g, tile, Theme.white, Theme.rgb(238, 243, 250), 512 - (512 - margin), 512 + (512 - margin))
        // On the Mac nothing may reach over the tile, or the system puts the icon on a gray one of its own.
        let edge = small && margin < 50
        g.setStrokeColor(Theme.rgb(11, 42, 91, edge ? 0.16 : 0.08))
        g.setLineWidth(edge ? 20 : 3)
        g.addPath(tile); g.strokePath()

        let k = (512 - margin) / 412                                    // the mark grows with the tile
        g.translateBy(x: 512, y: 512); g.scaleBy(x: k, y: k); g.translateBy(x: -512, y: -512)
        mark(g, small)
    }

    private static func mark(_ g: CGContext, _ small: Bool) {
        let top = Theme.rgb(75, 160, 255), bottom = Theme.accent
        let page = small ? CGRect(x: 403, y: 190, width: 218, height: 644) : CGRect(x: 408, y: 226, width: 208, height: 572)
        let seen = small ? CGRect(x: 403, y: 322, width: 218, height: 380) : CGRect(x: 408, y: 366, width: 208, height: 292)
        g.saveGState()
        g.addPath(Theme.round(page, 48)); g.clip()
        g.setFillColor(Theme.rgb(166, 205, 255)); g.fill(page)
        fill(g, CGPath(rect: seen, transform: nil), top, bottom, 230, 800)
        g.restoreGState()
        if !small {
            g.setFillColor(Theme.white)
            for (y, w) in [(424, 120), (496, 120), (568, 76)] as [(CGFloat, CGFloat)] { g.addPath(Theme.round(CGRect(x: 452, y: y, width: w, height: 32), 16)) }
            g.fillPath()
        }
        let hw: CGFloat = small ? 286 : 242, hh: CGFloat = small ? 190 : 146, arm: CGFloat = small ? 84 : 78, r: CGFloat = 58
        let p = CGMutablePath()
        for i in [CGFloat(-1), 1] { for j in [CGFloat(-1), 1] {
            let x = 512 + i * hw, y = 512 + j * hh
            p.move(to: CGPoint(x: x - i * arm, y: y))
            p.addLine(to: CGPoint(x: x - i * r, y: y))
            p.addQuadCurve(to: CGPoint(x: x, y: y - j * r), control: CGPoint(x: x, y: y))
            p.addLine(to: CGPoint(x: x, y: y - j * arm))
        } }
        fill(g, p.copy(strokingWithWidth: small ? 80 : 54, lineCap: .round, lineJoin: .round, miterLimit: 10), top, bottom, 230, 800)
    }

    private static func fill(_ g: CGContext, _ p: CGPath, _ a: CGColor, _ b: CGColor, _ y0: CGFloat, _ y1: CGFloat) {
        g.saveGState()
        g.addPath(p); g.clip()
        let c = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [a, b] as CFArray, locations: [0, 1])!
        g.drawLinearGradient(c, start: CGPoint(x: 0, y: y0), end: CGPoint(x: 0, y: y1), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        g.restoreGState()
    }

    /// Close to the shape of the system's own icons: a superellipse of the fifth degree.
    private static func squircle(_ c: CGPoint, _ h: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.addLines(between: (0..<360).map { i in
            let t = CGFloat(i) / 180 * .pi, x = cos(t), y = sin(t)
            return CGPoint(x: c.x + h * copysign(pow(abs(x), 0.4), x), y: c.y + h * copysign(pow(abs(y), 0.4), y))
        })
        p.closeSubpath()
        return p
    }

    /// For the menu bar; the system colours it.
    static let menuBar: NSImage = {
        let i = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            // Drawn by hand on whole points, so that no edge is blurred at this size.
            let g = NSGraphicsContext.current!.cgContext
            g.setLineWidth(2)
            g.setLineJoin(.round)
            for x in [CGFloat(2), 16] { for y in [CGFloat(5), 13] {
                let dx: CGFloat = x < 9 ? 3 : -3, dy: CGFloat = y < 9 ? 3 : -3
                g.addLines(between: [CGPoint(x: x + dx, y: y), CGPoint(x: x, y: y), CGPoint(x: x, y: y + dy)])
                g.strokePath()
            } }
            g.addPath(Theme.round(CGRect(x: 7, y: 1, width: 4, height: 16), 1.5))
            g.fillPath()
            return true
        }
        i.isTemplate = true
        i.accessibilityDescription = "Sidesnip"
        return i
    }()
}
