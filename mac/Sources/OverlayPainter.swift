import AppKit

/// Draws the small pieces on top of the frozen screen. Contexts have global coordinates with y pointing down.
extension Overlay {
    static let frameWidth: CGFloat = 3

    /// Outer edge of the frame: just outside the region, but never off the screen.
    var frameRect: CGRect {
        let mon = monitors.filter { $0.frame.intersects(region) }.reduce(CGRect.null) { $0.union($1.frame) }
        return region.insetBy(dx: -2, dy: -2).intersection(mon)
    }

    var handleRects: [CGRect] {
        guard !picking, long == nil else { return [] }
        let f = frameRect.insetBy(dx: Self.frameWidth / 2, dy: Self.frameWidth / 2), d: CGFloat = 10
        var out: [CGRect] = []
        for (i, x) in [f.minX, f.midX, f.maxX].enumerated() { for (j, y) in [f.minY, f.midY, f.maxY].enumerated() where i != 1 || j != 1 {
            out.append(CGRect(x: (x - d / 2).rounded(), y: (y - d / 2).rounded(), width: d, height: d))
        } }
        return out
    }

    // MARK: annotations

    // Where they are on screen, and painting in the coordinates of the annotations themselves. Of a long picture only what is visible.
    private func onScreen(_ r: CGRect) -> CGRect {
        let s = r.offsetBy(dx: origin.x, dy: origin.y)
        return (long == nil ? s : s.intersection(sel)).integral
    }
    func toMarks(_ g: CGContext) { g.translateBy(x: origin.x, y: origin.y) }
    var marksRect: CGRect { marks.isEmpty ? .zero : onScreen(marks.reduce(CGRect.null) { $0.union($1.bounds) }) }
    var liveRect: CGRect { live.map { onScreen($0.bounds) } ?? .zero }

    func paintMarks(_ g: CGContext, scale: CGFloat) { for m in marks { m.draw(g, scale: scale, mosaic: { mosaic.paint($0) }) } }
    func paintLive(_ g: CGContext, scale: CGFloat) { live?.draw(g, scale: scale, mosaic: { mosaic.paint($0) }) }

    /// The shapes that show their frame: the chosen one and the one under the pointer.
    private var framed: [Mark] {
        guard mode == .ready || mode == .stretch else { return [] }
        return [chosen, shown === chosen ? nil : shown].compactMap { $0 }
    }
    var shapeHandlesRect: CGRect {
        let all = framed.flatMap { $0.handles(in: area) }.reduce(CGRect.null) { $0.union(CGRect(origin: $1.at, size: .zero).insetBy(dx: -Mark.reach, dy: -Mark.reach)) }
        // Whole dots at the edge of the region too.
        return all.isNull ? .zero : all.offsetBy(dx: origin.x, dy: origin.y).intersection(sel.insetBy(dx: -Mark.reach, dy: -Mark.reach)).integral
    }

    func paintShapeHandles(_ g: CGContext, scale: CGFloat) {
        // A line an odd number of pixels wide is only sharp when its middle is on the middle of a pixel. The dots go along.
        let half = Int(scale.rounded()) % 2 == 1 ? 0.5 / scale : 0
        func px(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale + half }
        for m in framed {
            if m.tool != .arrow {
                let f = m.frame(in: area)
                g.setShouldAntialias(false)
                g.setStrokeColor(Theme.accent)
                g.setLineWidth(1)
                g.setLineDash(phase: 0, lengths: [3, 3])
                g.stroke(CGRect(x: px(f.minX), y: px(f.minY), width: px(f.maxX) - px(f.minX), height: px(f.maxY) - px(f.minY)))
                g.setLineDash(phase: 0, lengths: [])
                g.setShouldAntialias(true)
            }
            for h in m.handles(in: area) {                          // blue dots with a white rim, to be seen on any picture
                let r = CGRect(x: px(h.at.x), y: px(h.at.y), width: 0, height: 0)
                g.setFillColor(Theme.white)
                g.fillEllipse(in: r.insetBy(dx: -Mark.dot, dy: -Mark.dot))
                g.setFillColor(Theme.accent)
                g.fillEllipse(in: r.insetBy(dx: -4.5, dy: -4.5))
            }
        }
    }

    // MARK: text

    private static func text(_ s: String, _ font: NSFont, _ color: NSColor) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color])
    }
    private static let small = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    private static let label = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .regular)

    // MARK: scroll bar of a long picture

    func paintScrollBar(_ g: CGContext) {
        g.setFillColor(Theme.rgb(90, 90, 90, 150.0 / 255))
        g.addPath(Theme.round(scrollBar, 3))
        g.fillPath()
    }

    // MARK: size label

    private var labelText: String { let (w, h) = pixelSize; return "\(w) x \(h)" }

    /// Above the region, or inside it when there is no room; there the picture may be white, so it gets a shadow.
    private var labelInside: Bool {
        let m = monitor(at: region.origin)
        return region.minY - 22 < m.frame.minY + m.notch
    }

    var labelRect: CGRect {
        let z = Self.text(labelText, Self.label, .white).size(), r = region
        let y = labelInside ? max(r.minY, monitor(at: r.origin).frame.minY + monitor(at: r.origin).notch) + 8 : r.minY - 22
        return CGRect(x: (r.minX + 5).rounded(), y: y.rounded(), width: ceil(z.width) + 4, height: ceil(z.height) + 4)
    }

    func paintLabel(_ g: CGContext) {
        let r = labelRect
        if labelInside { g.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: Theme.rgb(0, 0, 0, 0.9)) }
        Self.text(labelText, Self.label, .white).draw(at: r.origin)
    }

    // MARK: magnifier

    private static let cells = 17, cell: CGFloat = 8
    private var magnifierLines: [String] {
        ["X \(Int(cur.x.rounded(.down)))  Y \(Int(cur.y.rounded(.down)))   \(colorText)", toast ?? "C 复制颜色 · 右键退出", "单击选窗口 · 拖动选区域"]
    }

    var magnifierRect: CGRect {
        let m = monitor(at: cur).frame, off: CGFloat = 20
        let w: CGFloat = 180, h = CGFloat(Self.cells) * Self.cell + 3 * 20 + 6
        var x = cur.x + off, y = cur.y + off
        if x + w > m.maxX { x = cur.x - off - w }
        if y + h > m.maxY { y = cur.y - off - h }
        return CGRect(x: x.rounded(), y: y.rounded(), width: w, height: h)
    }

    func paintMagnifier(_ g: CGContext) {
        let r = magnifierRect, n = Self.cells, c = Self.cell, d = CGFloat(n) * c, m = monitor(at: cur)
        g.setFillColor(Theme.rgb(30, 30, 32, 225.0 / 255))
        g.fill(r)
        let zoom = CGRect(x: r.minX + (r.width - d) / 2, y: r.minY, width: d, height: d)
        // The pixel under the pointer is in the middle cell; past the edge of the screen it stays dark.
        let x = Int(((cur.x - m.frame.minX) * m.scale).rounded(.down)) - n / 2, y = Int(((cur.y - m.frame.minY) * m.scale).rounded(.down)) - n / 2
        let want = CGRect(x: x, y: y, width: n, height: n), have = want.intersection(CGRect(x: 0, y: 0, width: m.image.width, height: m.image.height))
        if !have.isEmpty, let part = m.image.cropping(to: have) {
            let to = CGRect(x: zoom.minX + (have.minX - want.minX) * c, y: zoom.minY + (have.minY - want.minY) * c, width: have.width * c, height: have.height * c)
            g.drawUpright(part, in: to)
        }
        g.setFillColor(Theme.accent.copy(alpha: 110.0 / 255)!)
        let a = CGFloat(n / 2) * c
        g.fill([CGRect(x: zoom.minX, y: zoom.minY + a, width: a, height: c), CGRect(x: zoom.minX + a + c, y: zoom.minY + a, width: a, height: c),
                CGRect(x: zoom.minX + a, y: zoom.minY, width: c, height: a), CGRect(x: zoom.minX + a, y: zoom.minY + a + c, width: c, height: a)])
        g.setStrokeColor(Theme.white)
        g.setLineWidth(1)
        g.stroke(r.insetBy(dx: 0.5, dy: 0.5))
        for (i, s) in magnifierLines.enumerated() {
            Self.text(s, Self.small, .white).draw(at: CGPoint(x: r.minX + 8, y: zoom.maxY + 6 + CGFloat(i) * 20))
        }
    }

    // MARK: toolbar

    private var tip: (text: NSAttributedString, rect: CGRect)? {
        guard let hot, !buttons[hot].tip.isEmpty else { return nil }
        let t = Self.text(buttons[hot].tip, Self.small, .white), z = t.size(), w = ceil(z.width) + 16, h = ceil(z.height) + 8
        let m = monitor(at: bar.origin)
        var y = (!sub.isEmpty && sub.maxY <= bar.minY ? sub.minY : bar.minY) - h - 6
        if y < m.frame.minY + m.notch { y = max(bar.maxY, sub.maxY) + 6 }
        let x = max(m.frame.minX, min(m.frame.maxX - w, buttons[hot].rect.midX - w / 2))
        return (t, CGRect(x: x.rounded(), y: y.rounded(), width: w, height: h))
    }

    /// Everything the toolbar covers, with its shadow and the name of the button under the pointer.
    var toolbarRect: CGRect {
        if bar.isEmpty || mode != .ready { return .zero }       // out of the way while something is being dragged
        var r = bar.insetBy(dx: -8, dy: -8)
        if !sub.isEmpty { r = r.union(sub.insetBy(dx: -8, dy: -8)) }
        if let tip { r = r.union(tip.rect) }
        return r
    }

    func paintToolbar(_ g: CGContext, scale: CGFloat) {
        func panel(_ r: CGRect) {
            for i in stride(from: CGFloat(3), through: 1, by: -1) {          // soft shadow
                g.setFillColor(Theme.rgb(0, 0, 0, 16.0 / 255))
                g.addPath(Theme.round(CGRect(x: r.minX - i, y: r.minY - i + 1, width: r.width + 2 * i, height: r.height + 2 * i), 8 + i))
                g.fillPath()
            }
            g.setFillColor(Theme.bar)
            g.addPath(Theme.round(r, 8))
            g.fillPath()
        }
        panel(bar)
        g.setFillColor(Theme.line)
        for x in separators { g.fill(CGRect(x: x, y: bar.minY, width: 1, height: bar.height)) }
        if !sub.isEmpty { panel(sub) }
        for (i, b) in buttons.enumerated() {
            if i == hot {
                let d: CGFloat = b.id == "size" || b.id == "color" ? 1 : 7
                g.setFillColor(Theme.hover)
                g.addPath(Theme.round(b.rect.insetBy(dx: d, dy: d), 5))
                g.fillPath()
            }
            paintButton(g, b, scale)
        }
        if let tip {
            g.setFillColor(Theme.rgb(50, 50, 52))
            g.addPath(Theme.round(tip.rect, 4))
            g.fillPath()
            tip.text.draw(at: CGPoint(x: tip.rect.minX + 8, y: tip.rect.minY + 4))
        }
    }

    private func paintButton(_ g: CGContext, _ b: Button, _ scale: CGFloat) {
        let c = CGPoint(x: b.rect.midX, y: b.rect.midY), on = isOn(b)
        func disc(_ r: CGFloat) -> CGRect { CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r) }
        switch b.id {
        case "size":
            g.setFillColor(on ? Theme.accent : Theme.faint)
            g.fillEllipse(in: disc(2 + CGFloat(b.arg) * 1.8))
        case "color":
            g.setFillColor(Theme.palette[b.arg])
            g.fillEllipse(in: disc(8))
            if b.arg == Theme.palette.count - 1 { g.setStrokeColor(Theme.faint); g.setLineWidth(1); g.strokeEllipse(in: disc(8)) }
            if on { g.setStrokeColor(Theme.accent); g.setLineWidth(1.6); g.strokeEllipse(in: disc(11)) }
        default:
            let color = on || b.id == "ok" ? Theme.accent : b.id == "cancel" ? Theme.red : b.id == "undo" && !canUndo ? Theme.faint : Theme.ink
            Icons.draw(g, b.id, at: c, scale: scale, color: color)
        }
    }
}
