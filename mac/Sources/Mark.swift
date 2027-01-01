import AppKit

/// What a pull moves: sides of a region or a shape, one end of an arrow, or all of a shape.
struct Edges: OptionSet {
    let rawValue: Int
    static let left = Edges(rawValue: 1), right = Edges(rawValue: 2), top = Edges(rawValue: 4), bottom = Edges(rawValue: 8)
    static let tail = Edges(rawValue: 16), tip = Edges(rawValue: 32), whole = Edges(rawValue: 64)
}

/// One annotation, in global points. Changing one means putting a changed copy in its place, so undo can keep the old ones;
/// only a stroke that is still being drawn grows.
final class Mark {
    let tool: Tool, color: CGColor, size: Int, text: String
    private(set) var points: [CGPoint]

    static let widths: [CGFloat] = [3, 5, 9], fontSizes: [CGFloat] = [16, 22, 34]
    var width: CGFloat { Self.widths[size] * (tool == .mosaic ? 5 : 1) }

    init(tool: Tool, color: CGColor, size: Int, points: [CGPoint], text: String = "") {
        self.tool = tool; self.color = color; self.size = size; self.points = points; self.text = text
    }

    func with(_ points: [CGPoint]) -> Mark { Mark(tool: tool, color: color, size: size, points: points, text: text) }
    func add(_ p: CGPoint) { points.append(p) }

    var box: CGRect {
        let a = points[0], b = points[points.count - 1]
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// Everything the mark may paint on.
    var bounds: CGRect {
        switch tool {
        case .text: return grip.insetBy(dx: -4, dy: -4)
        case .arrow: return box.insetBy(dx: -(width * 3 + 8), dy: -(width * 3 + 8))
        default:
            let r = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            return r.insetBy(dx: -width / 2 - 1, dy: -width / 2 - 1)
        }
    }

    /// Too small to have been meant.
    var worth: Bool { ![.rect, .ellipse, .arrow].contains(tool) || (points.count == 2 && box.width + box.height > 4) }

    // MARK: text

    /// Laid out like the text box it was typed in, so nothing moves when the text is placed.
    static func layout(_ s: String, size: Int, color: CGColor) -> (NSTextStorage, NSLayoutManager, NSTextContainer) {
        let storage = NSTextStorage(string: s, attributes: [.font: font(size), .foregroundColor: NSColor(cgColor: color)!])
        let manager = NSLayoutManager(), container = NSTextContainer(size: CGSize(width: 100_000, height: 100_000))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        return (storage, manager, container)
    }
    static func font(_ size: Int) -> NSFont { .systemFont(ofSize: fontSizes[size]) }

    /// Area of a placed text; it can be dragged there. Empty for everything else.
    private(set) lazy var grip: CGRect = {
        guard tool == .text else { return .zero }
        let (storage, manager, container) = Self.layout(text, size: size, color: color)
        return withExtendedLifetime(storage) {
            var z = manager.usedRect(for: container).size
            if manager.extraLineFragmentTextContainer != nil { z.height = max(z.height, manager.extraLineFragmentRect.maxY) }
            return CGRect(origin: points[0], size: CGSize(width: ceil(z.width), height: ceil(z.height)))
        }
    }()

    // MARK: moving and stretching

    /// Squares, circles and arrows can be moved and pulled into another shape after they were drawn.
    var stretchy: Bool { points.count == 2 && [.rect, .ellipse, .arrow].contains(tool) }

    /// Radius of a dot with its rim; how near the pointer has to be to one.
    static let dot: CGFloat = 6, reach: CGFloat = 7

    private static func within(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(hi, v)) }

    /// The dashed frame: right around the whole thickness of the line, touching it, but never outside the area.
    func frame(in area: CGRect) -> CGRect {
        let b = box.insetBy(dx: -(width / 2 + 0.5), dy: -(width / 2 + 0.5)), x1 = max(area.minX, area.maxX - 1), y1 = max(area.minY, area.maxY - 1)
        let l = Self.within(b.minX, area.minX, x1), t = Self.within(b.minY, area.minY, y1)
        return CGRect(x: l, y: t, width: Self.within(b.maxX, area.minX, x1) - l, height: Self.within(b.maxY, area.minY, y1) - t)
    }

    /// The dots to pull at. The frame runs through the middle of every dot; those of an arrow are just beyond its ends.
    func handles(in area: CGRect) -> [(at: CGPoint, pulls: Edges)] {
        if tool == .arrow {
            let x1 = max(area.minX, area.maxX - 1), y1 = max(area.minY, area.maxY - 1), a = points[0], b = points[1], len = hypot(b.x - a.x, b.y - a.y)
            let d = len < 1 ? CGPoint(x: Self.dot + 1, y: 0) : CGPoint(x: (b.x - a.x) * (Self.dot + 1) / len, y: (b.y - a.y) * (Self.dot + 1) / len)
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: Self.within(x, area.minX, x1), y: Self.within(y, area.minY, y1)) }
            return [(at(a.x - d.x, a.y - d.y), .tail), (at(b.x + d.x, b.y + d.y), .tip)]
        }
        let b = frame(in: area)
        var out: [(CGPoint, Edges)] = []
        let across: [(CGFloat, Edges)] = [(b.minX, .left), (b.midX, []), (b.maxX, .right)]
        let along: [(CGFloat, Edges)] = [(b.minY, .top), (b.midY, []), (b.maxY, .bottom)]
        for (x, h) in across {
            for (y, v) in along where !h.union(v).isEmpty { out.append((CGPoint(x: x, y: y), h.union(v))) }
        }
        return out
    }

    /// What the dot at this point pulls; nothing if there is none.
    func handle(at p: CGPoint, in area: CGRect) -> Edges {
        if tool != .arrow {
            let f = frame(in: area)                         // the middle is never a dot, so that a tiny shape can be moved too
            let inner = f.insetBy(dx: min(Self.reach, f.width / 4), dy: min(Self.reach, f.height / 4))
            if p.x > inner.minX && p.x < inner.maxX && p.y > inner.minY && p.y < inner.maxY { return [] }
        }
        for h in handles(in: area) where abs(p.x - h.at.x) <= Self.reach && abs(p.y - h.at.y) <= Self.reach { return h.pulls }
        return []
    }

    /// Whether this point is inside the frame (an arrow has none).
    func inFrame(_ p: CGPoint, in area: CGRect) -> Bool {
        let f = frame(in: area).insetBy(dx: -4, dy: -4)
        return tool != .arrow && p.x >= f.minX && p.x <= f.maxX && p.y >= f.minY && p.y <= f.maxY
    }

    /// Whether a shape that is not chosen is taken here: everywhere from its frame to its line, without a gap.
    /// Only the hollow inside its line is left out, so that something else can be drawn there.
    func takes(_ p: CGPoint, in area: CGRect) -> Bool {
        let tol = max(5, width / 2 + 3), b = box
        switch tool {
        case .rect:
            return inFrame(p, in: area) && !(p.x > b.minX + tol && p.x < b.maxX - tol && p.y > b.minY + tol && p.y < b.maxY - tol)
        case .ellipse:
            guard inFrame(p, in: area) else { return false }
            let rx = max(1, b.width / 2), ry = max(1, b.height / 2), dx = p.x - b.midX, dy = p.y - b.midY, k = hypot(dx / rx, dy / ry)
            return k >= 1 || (k < 1e-6 ? min(rx, ry) : (1 - k) / k * hypot(dx, dy)) <= tol
        case .arrow:
            let a = points[0], ax = points[1].x - a.x, ay = points[1].y - a.y
            let k = Self.within(((p.x - a.x) * ax + (p.y - a.y) * ay) / max(1, ax * ax + ay * ay), 0, 1)
            return hypot(p.x - a.x - k * ax, p.y - a.y - k * ay) <= tol
        default: return false
        }
    }

    /// With the given sides moved, or all of it.
    func stretched(_ e: Edges, by d: CGPoint) -> Mark {
        if e == .whole { return with(points.map { CGPoint(x: $0.x + d.x, y: $0.y + d.y) }) }
        if e == .tail || e == .tip {
            var p = points
            let i = e == .tail ? 0 : 1
            p[i] = CGPoint(x: p[i].x + d.x, y: p[i].y + d.y)
            return with(p)
        }
        let b = box
        return with([CGPoint(x: b.minX + (e.contains(.left) ? d.x : 0), y: b.minY + (e.contains(.top) ? d.y : 0)),
                     CGPoint(x: b.maxX + (e.contains(.right) ? d.x : 0), y: b.maxY + (e.contains(.bottom) ? d.y : 0))])
    }

    // MARK: drawing

    /// Into a context with global coordinates, y down. `mosaic` paints the pixelated screen.
    func draw(_ g: CGContext, scale: CGFloat, mosaic: (CGContext) -> Void) {
        g.saveGState()
        defer { g.restoreGState() }
        g.setStrokeColor(color)
        g.setFillColor(color)
        g.setLineWidth(width)
        g.setLineJoin(.round)
        g.setLineCap(.round)
        switch tool {
        case .rect where points.count == 2:
            // A line an odd number of pixels wide is only sharp when its middle is on the middle of a pixel.
            let half = Int((width * scale).rounded()) % 2 == 1 ? 0.5 / scale : 0
            g.stroke(box.offsetBy(dx: half, dy: half))
        case .ellipse where points.count == 2: g.strokeEllipse(in: box)
        case .arrow where points.count == 2: arrow(g)
        case .pen:
            g.addPath(stroke)
            g.fillPath()
        case .mosaic:
            g.setShouldAntialias(false)
            g.addPath(stroke)
            g.clip()
            mosaic(g)
        case .text:
            let (storage, manager, container) = Self.layout(text, size: size, color: color)
            let was = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: true)
            g.setShouldSmoothFonts(false)               // the same weight on screen and in the picture
            withExtendedLifetime(storage) { manager.drawGlyphs(forGlyphRange: manager.glyphRange(for: container), at: points[0]) }
            NSGraphicsContext.current = was
        default: break
        }
    }

    /// Outline of a brush stroke; a single point gives a dot.
    private var stroke: CGPath {
        if points.count == 1 {
            return CGPath(ellipseIn: CGRect(x: points[0].x - width / 2, y: points[0].y - width / 2, width: width, height: width), transform: nil)
        }
        let p = CGMutablePath()
        p.addLines(between: points)
        return p.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10)
    }

    /// Solid, thin at the tail and thick at the head.
    private func arrow(_ g: CGContext) {
        let a = points[0], b = points[1], len = hypot(b.x - a.x, b.y - a.y)
        guard len >= 1 else { return }
        let u = CGPoint(x: (b.x - a.x) / len, y: (b.y - a.y) / len)
        let head = min(len * 0.6, width * 3 + 8), hw = head * 0.52, sw = hw * 0.45
        func at(_ back: CGFloat, _ side: CGFloat) -> CGPoint { CGPoint(x: b.x - u.x * back - u.y * side, y: b.y - u.y * back + u.x * side) }
        g.addLines(between: [at(len, 0.6), at(head * 0.85, sw), at(head, hw), b, at(head, -hw), at(head * 0.85, -sw), at(len, -0.6)])
        g.closePath()
        g.fillPath()
    }
}

/// The picture in blocks, used as the paint of the mosaic brush. Always made from the untouched picture.
struct Mosaic {
    static let block: CGFloat = 12
    private let parts: [(image: CGImage, frame: CGRect)]

    init(_ sources: [(image: CGImage, scale: CGFloat, at: CGPoint)]) {
        parts = sources.compactMap { m in
            let n = max(1, Int((Self.block * m.scale).rounded()))
            guard let small = Self.shrink(m.image, n) else { return nil }
            let side = CGFloat(n) / m.scale
            return (small, CGRect(x: m.at.x, y: m.at.y, width: CGFloat(small.width) * side, height: CGFloat(small.height) * side))
        }
    }

    func paint(_ g: CGContext) {
        for p in parts { g.drawUpright(p.image, in: p.frame) }
    }

    /// One pixel for each block, holding its average colour. In strips, because a long picture can be very large.
    private static func shrink(_ image: CGImage, _ n: Int) -> CGImage? {
        let w = image.width, h = image.height, cols = (w + n - 1) / n, rows = (h + n - 1) / n, strip = 64
        let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let space = image.colorSpace, space.model == .rgb,
              let to = CGContext(data: nil, width: cols, height: rows, bitsPerComponent: 8, bytesPerRow: cols * 4, space: space, bitmapInfo: info) else { return nil }
        let d = to.data!.assumingMemoryBound(to: UInt8.self)
        DispatchQueue.concurrentPerform(iterations: (rows + strip - 1) / strip) { k in
            let first = k * strip, last = min(rows, first + strip), y0 = first * n, high = min(h, last * n) - y0
            guard let part = image.cropping(to: CGRect(x: 0, y: y0, width: w, height: high)),
                  let from = CGContext(data: nil, width: w, height: high, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info) else { return }
            from.draw(part, in: CGRect(x: 0, y: 0, width: w, height: high))
            let s = from.data!.assumingMemoryBound(to: UInt8.self)
            for by in first..<last { for bx in 0..<cols {
                let x1 = min(w, (bx + 1) * n), top = by * n - y0, end = min(high, top + n)
                var b = 0, gr = 0, r = 0
                for y in top..<end {
                    var p = s + (y * w + bx * n) * 4
                    for _ in (bx * n)..<x1 { b += Int(p[0]); gr += Int(p[1]); r += Int(p[2]); p += 4 }
                }
                let count = (x1 - bx * n) * (end - top), o = d + (by * cols + bx) * 4
                o[0] = UInt8(b / count); o[1] = UInt8(gr / count); o[2] = UInt8(r / count); o[3] = 255
            } }
        }
        return to.makeImage()
    }
}

extension CGContext {
    /// Images are drawn bottom up; this is for contexts with y pointing down. Pixels stay hard-edged.
    func drawUpright(_ image: CGImage, in r: CGRect) {
        saveGState()
        interpolationQuality = .none
        translateBy(x: r.minX, y: r.maxY)
        scaleBy(x: 1, y: -1)
        draw(image, in: CGRect(origin: .zero, size: r.size))
        restoreGState()
    }
}
