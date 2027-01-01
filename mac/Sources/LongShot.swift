import AppKit
import Carbon.HIToolbox

/// Helper window that never takes the focus.
private final class GhostPanel: NSPanel {
    init(_ r: CGRect, through: Bool) {
        let top = CGDisplayBounds(CGMainDisplayID()).height
        super.init(contentRect: NSRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        hasShadow = false
        isOpaque = false
        backgroundColor = .clear
        animationBehavior = .none
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        if through { ignoresMouseEvents = true }
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

/// The four buttons in the corner of the region.
final class LongBar: NSView {
    static let ids: [(String, LongShot.End)] = [("edit", .edit), ("save", .save), ("cancel", .cancel), ("ok", .copy)]
    private let act: (LongShot.End) -> Void
    private var hot: Int? { didSet { if hot != oldValue { needsDisplay = true } } }

    init(size: CGSize, act: @escaping (LongShot.End) -> Void) {
        self.act = act
        super.init(frame: CGRect(origin: .zero, size: size))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func at(_ e: NSEvent) -> Int? {
        let p = convert(e.locationInWindow, from: nil), i = Int(((p.x - 2) / 52).rounded(.down))
        return bounds.contains(p) && Self.ids.indices.contains(i) ? i : nil
    }
    override func mouseMoved(with e: NSEvent) { hot = at(e); NSCursor.pointingHand.set() }
    override func mouseExited(with e: NSEvent) { hot = nil }
    override func mouseDown(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) { if let i = at(e) { act(Self.ids[i].1) } }

    override func draw(_ r: NSRect) {
        guard let g = NSGraphicsContext.current?.cgContext else { return }
        g.translateBy(x: 0, y: bounds.height)            // the icons expect y to point down
        g.scaleBy(x: 1, y: -1)
        g.setFillColor(Theme.bar)
        g.addPath(Theme.round(bounds, 8))
        g.fillPath()
        for (i, b) in Self.ids.enumerated() {
            let c = CGPoint(x: 28 + 52 * CGFloat(i), y: bounds.midY)
            if i == hot {
                g.setFillColor(Theme.hover)
                g.addPath(Theme.round(CGRect(x: c.x - 17, y: c.y - 17, width: 34, height: 34), 5))
                g.fillPath()
            }
            Icons.draw(g, b.0, at: c, scale: window?.backingScaleFactor ?? 2, color: b.1 == .cancel ? Theme.red : b.1 == .copy ? Theme.accent : Theme.ink)
        }
    }
}

/// The growing picture beside the region. Once it is taller than the window it follows the part that is on screen, up or down.
private final class PreviewView: NSView {
    private let picture = CALayer(), strip = CALayer(), label = CATextLayer()
    private let scale: CGFloat

    init(size: CGSize, scale: CGFloat) {
        self.scale = scale
        super.init(frame: CGRect(origin: .zero, size: size))
        let root = CALayer()
        layer = root
        wantsLayer = true
        strip.frame = CGRect(x: 0, y: 0, width: size.width, height: 30)
        strip.backgroundColor = Theme.rgb(50, 50, 52)
        label.frame = CGRect(x: 4, y: 0, width: size.width - 8, height: 22)
        label.font = NSFont.systemFont(ofSize: 12)
        label.fontSize = 12
        label.alignmentMode = .center
        label.truncationMode = .end
        label.foregroundColor = Theme.white
        label.contentsScale = scale
        strip.addSublayer(label)
        root.addSublayer(picture)
        root.addSublayer(strip)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ thumb: Thumb, hint: String?, space: CGColorSpace) {
        let high = Int(bounds.height * scale)
        let image = thumb.read { p, rows, focus -> CGImage? in
            if rows == 0 { return nil }
            let n = min(rows, high), from = max(0, min(rows - n, focus - n / 2))
            guard let data = CFDataCreate(nil, UnsafeRawPointer(p + from * thumb.W).assumingMemoryBound(to: UInt8.self), n * thumb.W * 4),
                  let provider = CGDataProvider(data: data) else { return nil }
            return CGImage(width: thumb.W, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: thumb.W * 4, space: space,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let image {
            picture.contents = image
            picture.frame = CGRect(x: 0, y: 0, width: bounds.width, height: CGFloat(image.height) / scale)
        }
        strip.isHidden = hint == nil
        label.string = hint
        CATransaction.commit()
    }
}

/// Long screenshot: dimmed surroundings, four buttons in the corner of the region, live preview. The region itself is not covered
/// by any window, so wheel and clicks reach the program below, which also keeps the focus.
final class LongShot {
    enum End { case cancel, edit, save, copy }

    let region: CGRect                               // global points
    let joiner: Joiner
    private let display: CGDirectDisplayID, scale: CGFloat, space: CGColorSpace
    private let stream: RegionStream
    private var panels: [NSPanel] = []
    private let preview: PreviewView
    /// Esc for as long as it runs: the scrolled window keeps the focus, so it has to be a system-wide key.
    private var escape: HotKey?
    private var closing = false, repaint = false
    private let lock = NSLock()
    /// Called once on the main queue; no picture when cancelled or failed.
    var onDone: (Shot?, End) -> Void = { _, _ in }

    /// In the upper right corner of the region, or beside it when it is small.
    static func barRect(_ r: CGRect, _ mon: CGRect) -> CGRect {
        let w: CGFloat = 212, h: CGFloat = 48, gap: CGFloat = 10
        if r.width >= w * 1.3 && r.height >= h * 3 { return CGRect(x: r.maxX - w, y: r.minY, width: w, height: h) }
        let x = max(mon.minX, min(mon.maxX - w, r.maxX - w))
        return CGRect(x: x, y: r.maxY + gap + h <= mon.maxY ? r.maxY + gap : max(mon.minY, r.minY - gap - h), width: w, height: h)
    }

    /// 30 % of the region's width, to its right, else to its left, else over its lower right corner.
    static func previewRect(_ r: CGRect, _ mon: CGRect) -> CGRect {
        let gap: CGFloat = 10, least: CGFloat = 150, want = max(least, min(384, (r.width * 0.3).rounded(.down)))
        let right = mon.maxX - r.maxX - gap, left = r.minX - mon.minX - gap
        let bottom = min(mon.maxY, max(r.maxY, mon.minY + 420)), h = bottom - mon.minY - gap
        if right >= least { return CGRect(x: r.maxX + gap, y: bottom - h, width: min(want, right.rounded(.down)), height: h) }
        if left >= least { let w = min(want, left.rounded(.down)); return CGRect(x: r.minX - gap - w, y: bottom - h, width: w, height: h) }
        let w = min(want, 220)
        return CGRect(x: r.maxX - gap - w, y: r.minY + (r.height * 0.4).rounded(), width: w, height: (r.height * 0.6).rounded() - gap)
    }

    /// What is around the region: never over it.
    static func around(_ r: CGRect, _ mon: CGRect) -> [CGRect] {
        let i = r.intersection(mon)
        if i.isEmpty { return [mon] }
        return [CGRect(x: mon.minX, y: mon.minY, width: mon.width, height: i.minY - mon.minY), CGRect(x: mon.minX, y: i.maxY, width: mon.width, height: mon.maxY - i.maxY),
                CGRect(x: mon.minX, y: i.minY, width: i.minX - mon.minX, height: i.height), CGRect(x: i.maxX, y: i.minY, width: mon.maxX - i.maxX, height: i.height)]
            .filter { $0.width > 0 && $0.height > 0 }
    }

    init(region r: CGRect, on m: Monitor) {
        region = r; display = m.id; scale = m.scale
        space = m.image.colorSpace ?? CGDisplayCopyColorSpace(m.id)
        let box = Self.previewRect(r, m.frame)
        joiner = Joiner(width: Int((r.width * m.scale).rounded()), height: Int((r.height * m.scale).rounded()), scale: Int(m.scale.rounded()),
                        thumbWidth: Int(box.width * m.scale))
        stream = RegionStream(joiner: joiner)
        preview = PreviewView(size: box.size, scale: m.scale)
        for s in NSScreen.screens {
            guard let id = s.displayID else { continue }
            for part in Self.around(r, CGDisplayBounds(id)) {
                let p = GhostPanel(part, through: false)
                p.backgroundColor = NSColor(cgColor: Theme.shade)!
                panels.append(p)
            }
        }
        let p = GhostPanel(box, through: true)
        p.contentView = preview
        panels.append(p)
        let at = Self.barRect(r, m.frame), b = GhostPanel(at, through: false)
        b.contentView = LongBar(size: at.size) { [weak self] in self?.finish($0) }
        panels.append(b)
        joiner.onPreview = { [weak self] in self?.previewChanged() }
        stream.onStop = { [weak self] e in Log.write("读屏中断：\(e)"); self?.finish(.edit) }     // keep what is there
    }

    func show() {
        #if WEBTEST
        panels.last?.orderFrontRegardless()          // out of the way of whoever is working at the computer
        #else
        for p in panels { p.orderFrontRegardless() }
        #endif
        preview.show(joiner.thumb, hint: joiner.hint, space: space)
        escape = HotKey(Combo(code: kVK_Escape, mods: [])) { [weak self] in self?.finish(.cancel) }
        Task { @MainActor in
            do { try await stream.start(display: display, region: region) } catch {
                Log.write("长截图无法开始：\(error)")
                finish(.copy)
            }
        }
    }

    private func previewChanged() {
        if lock.withLock({ () -> Bool in let was = repaint; repaint = true; return was }) { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            lock.withLock { self.repaint = false }
            if !closing { preview.show(joiner.thumb, hint: joiner.hint, space: space) }
        }
    }

    func finish(_ how: End) {
        if closing { return }
        closing = true
        escape?.release()
        for p in panels { p.orderOut(nil) }
        Task { @MainActor in
            if how != .cancel {
                // A page that is still gliding or springing back gets a moment to come to rest.
                let limit = Date().addingTimeInterval(0.5)
                repeat { try? await Task.sleep(for: .milliseconds(20)) } while joiner.quiet < 0.1 && Date() < limit
            }
            await stream.stop()
            let joiner = joiner, space = space
            let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                if how == .cancel { joiner.close(); return nil }
                return joiner.finish(space: space)
            }.value
            for p in panels { p.close() }
            panels = []
            onDone(image.map { Shot(image: $0, scale: scale) }, how)
        }
    }
}
