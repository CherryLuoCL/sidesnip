import AppKit

/// A layer that never animates by itself.
private class StillLayer: CALayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}
private final class StillShape: CAShapeLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

/// A small part of the overlay with its own bitmap, so that moving the mouse never redraws the whole screen.
private final class PieceLayer: StillLayer {
    var paint: (CGContext) -> Void = { _ in }
    var area = CGRect.zero                               // global points, y down

    override func draw(in g: CGContext) {
        g.translateBy(x: 0, y: bounds.height)
        g.scaleBy(x: 1, y: -1)
        g.translateBy(x: -area.minX, y: -area.minY)
        let was = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: true)
        paint(g)
        NSGraphicsContext.current = was
    }
}

/// Holds the layers. A view that hosts its own layers must not have subviews, so the text box is its neighbour.
private final class StageView: NSView {
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
}

/// The box in which an annotation is typed; looks exactly like the text that is placed afterwards.
private final class TypingView: NSTextView {
    override func menu(for event: NSEvent) -> NSMenu? { nil }

    static func make() -> TypingView {
        let storage = NSTextStorage(), manager = NSLayoutManager(), container = NSTextContainer(size: CGSize(width: 100_000, height: 100_000))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        let v = TypingView(frame: .zero, textContainer: container)
        storage.setAttributedString(NSAttributedString())
        v.keep = storage
        v.textContainerInset = .zero
        v.isRichText = false
        v.allowsUndo = true
        v.isVerticallyResizable = false
        v.isHorizontallyResizable = false
        v.focusRingType = .none
        v.isAutomaticQuoteSubstitutionEnabled = false
        v.isAutomaticDashSubstitutionEnabled = false
        v.isAutomaticTextReplacementEnabled = false
        v.isAutomaticSpellingCorrectionEnabled = false
        v.isContinuousSpellCheckingEnabled = false
        return v
    }
    private var keep: NSTextStorage?

    func style(size: Int, color: CGColor) {
        let c = NSColor(cgColor: color)!, f = Mark.font(size)
        typingAttributes = [.font: f, .foregroundColor: c]
        if let s = textStorage, s.length > 0, !hasMarkedText() { s.setAttributes(typingAttributes, range: NSRange(location: 0, length: s.length)) }
        insertionPointColor = c
        backgroundColor = c.brightnessComponentInRGB > 0.8 ? NSColor(white: 70.0 / 255, alpha: 1) : .white
    }

    var fitting: CGSize {
        let (s, m, c) = Mark.layout(string + "国", size: Mark.fontSizes.firstIndex(of: (typingAttributes[.font] as? NSFont)?.pointSize ?? 16) ?? 0, color: Theme.ink)
        return withExtendedLifetime(s) { let z = m.usedRect(for: c).size; return CGSize(width: ceil(z.width) + 12, height: ceil(z.height) + 2) }
    }
}

private extension NSColor {
    /// Lightness as in HSL: only white counts as bright here, not yellow.
    var brightnessComponentInRGB: CGFloat {
        guard let c = usingColorSpace(.sRGB) else { return 0 }
        return (max(c.redComponent, c.greenComponent, c.blueComponent) + min(c.redComponent, c.greenComponent, c.blueComponent)) / 2
    }
}

/// Shows one display's part of the overlay and passes on mouse and keys.
final class OverlayView: NSView, NSTextViewDelegate {
    private let core: Overlay
    private let monitor: Monitor
    private let picture = StillLayer(), shade = StillShape(), frameLine = StillShape(), handles = StillShape()
    private let label = PieceLayer(), magnifier = PieceLayer(), toolbar = PieceLayer()
    private let inside = StillLayer()                    // cuts the annotations off at the edge of the region
    private let placed = PieceLayer(), live = PieceLayer(), shapeHandles = PieceLayer()
    private let page = StillLayer(), scrollBar = PieceLayer()      // a long picture: the part that is visible
    private var drawnVersion = -1, drawnPage = CGRect.null
    private let stage: NSView
    private var typing: TypingView?

    init(core: Overlay, monitor: Monitor) {
        self.core = core
        self.monitor = monitor
        stage = StageView(frame: CGRect(origin: .zero, size: monitor.frame.size))
        super.init(frame: stage.frame)
        let root = StillLayer()
        stage.layer = root                               // before wantsLayer: that view only hosts layers
        stage.wantsLayer = true
        addSubview(stage)
        root.masksToBounds = true
        picture.contents = monitor.image
        picture.frame = bounds
        picture.magnificationFilter = .nearest
        for s in [shade, frameLine, handles] { s.frame = bounds; s.fillRule = .evenOdd }
        shade.fillColor = Theme.shade
        frameLine.fillColor = Theme.accent
        handles.fillColor = Theme.accent
        handles.fillRule = .nonZero
        inside.masksToBounds = true
        page.magnificationFilter = .nearest
        page.contentsScale = monitor.scale
        page.isHidden = core.long == nil
        inside.addSublayer(page)
        for l in [placed, live, shapeHandles, scrollBar] { l.contentsScale = monitor.scale; inside.addSublayer(l) }
        scrollBar.paint = { [unowned core] in core.paintScrollBar($0) }
        placed.paint = { [unowned core] in core.toMarks($0); core.paintMarks($0, scale: monitor.scale) }
        live.paint = { [unowned core] in core.toMarks($0); core.paintLive($0, scale: monitor.scale) }
        shapeHandles.paint = { [unowned core] in core.toMarks($0); core.paintShapeHandles($0, scale: monitor.scale) }
        for l in [picture, shade, inside, frameLine, handles, label, toolbar, magnifier] { l.contentsScale = monitor.scale; root.addSublayer(l) }
        label.paint = { [unowned core] in core.paintLabel($0) }
        magnifier.paint = { [unowned core] in core.paintMagnifier($0) }
        toolbar.paint = { [unowned core] in core.paintToolbar($0, scale: monitor.scale) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Global rectangle to this view, where y points up.
    private func local(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX - monitor.frame.minX, y: monitor.frame.maxY - r.maxY, width: r.width, height: r.height)
    }

    func refresh() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let hole = CGMutablePath()
        hole.addRect(bounds)
        hole.addRect(local(core.region).intersection(bounds))
        shade.path = core.region.intersects(monitor.frame) ? hole : CGPath(rect: bounds, transform: nil)
        let line = CGMutablePath(), f = core.frameRect
        line.addRect(local(f))
        let inner = f.insetBy(dx: Overlay.frameWidth, dy: Overlay.frameWidth)
        if !inner.isNull && !inner.isEmpty { line.addRect(local(inner)) }
        frameLine.path = line
        let squares = CGMutablePath()
        for r in core.handleRects { squares.addRect(local(r)) }
        handles.path = squares
        place(label, core.labelRect)
        place(magnifier, core.picking ? core.magnifierRect : .zero)
        place(toolbar, core.toolbarRect)
        inside.isHidden = core.picking
        inside.frame = local(core.sel)
        inside.bounds = inside.frame                     // so what is inside keeps the coordinates of this view
        if let long = core.long {
            if drawnPage != core.longPart {              // a whole long picture would be too large for the graphics card
                drawnPage = core.longPart
                page.contents = long.image.cropping(to: drawnPage)
            }
            page.frame = local(core.sel)
            place(scrollBar, core.scrollBar)
        }
        if drawnVersion != core.marksVersion { place(placed, core.marksRect); drawnVersion = core.marksVersion }
        place(live, core.liveRect)
        place(shapeHandles, core.shapeHandlesRect)
        CATransaction.commit()
        refreshTyping()
    }

    private func refreshTyping() {
        guard let at = core.typing, core.monitor(at: at).id == monitor.id else {
            if let t = typing {
                typing = nil
                t.delegate = nil
                t.removeFromSuperview()
                window?.makeFirstResponder(self)
            }
            return
        }
        let t: TypingView
        if let old = typing { t = old } else {
            t = TypingView.make()
            t.delegate = self
            typing = t
            addSubview(t)
        }
        t.style(size: core.size, color: Theme.palette[core.color])
        t.frame = local(CGRect(origin: at, size: t.fitting))
        if window?.firstResponder !== t { window?.makeKey(); window?.makeFirstResponder(t) }
    }

    /// Text in the open box, or nil if it is not on this display.
    var typedText: String? {
        guard let typing else { return nil }
        if typing.hasMarkedText() { typing.unmarkText() }    // accept what the input method has so far
        return typing.string
    }

    func textDidChange(_ n: Notification) {
        guard let t = typing, let at = core.typing else { return }
        t.frame = local(CGRect(origin: at, size: t.fitting))
    }

    func textView(_ v: NSTextView, doCommandBy s: Selector) -> Bool {
        guard s == #selector(cancelOperation(_:)) || s == #selector(NSTextView.complete(_:)) else { return false }
        core.finishText(keep: false)
        return true
    }

    private func place(_ l: PieceLayer, _ r: CGRect) {
        l.isHidden = r.isEmpty || !r.intersects(monitor.frame)
        if l.isHidden { return }
        l.area = r
        l.frame = local(r)
        l.setNeedsDisplay()
    }

    /// For tests: the same layers drawn into a bitmap.
    func snapshot() -> CGImage? {
        let w = monitor.image.width, h = monitor.image.height
        guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: monitor.image.colorSpace!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        g.scaleBy(x: monitor.scale, y: monitor.scale)
        flush()
        stage.layer!.render(in: g)
        return g.makeImage()
    }

    /// For tests: draw now whatever is waiting to be drawn.
    func flush() { for l in stage.layer!.sublayers! + inside.sublayers! { l.displayIfNeeded() } }

    // MARK: input

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func point(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil)
        return CGPoint(x: monitor.frame.minX + p.x, y: monitor.frame.maxY - p.y)
    }

    override func mouseDown(with e: NSEvent) { window?.makeKey(); core.mouseDown(point(e), clicks: e.clickCount); showPointer() }
    override func rightMouseDown(with e: NSEvent) { core.rightDown(point(e)); showPointer() }
    override func mouseMoved(with e: NSEvent) { core.mouseMoved(point(e)); showPointer() }
    override func mouseDragged(with e: NSEvent) { core.mouseMoved(point(e), shift: e.modifierFlags.contains(.shift)); showPointer() }
    override func mouseUp(with e: NSEvent) { core.mouseUp(point(e)); showPointer() }
    override func scrollWheel(with e: NSEvent) { core.scroll(to: core.scroll - e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 20)) }
    override func cursorUpdate(with e: NSEvent) { showPointer() }

    private func showPointer() {
        if core.busy { return }
        let c: NSCursor
        switch core.pointer {
        case .arrow: c = .arrow
        case .hand: c = .pointingHand
        case .cross: c = .crosshair
        case .text: c = .iBeam
        case .move: c = .openHand
        case .horizontal: c = Self.resize(.left, .resizeLeftRight)
        case .vertical: c = Self.resize(.top, .resizeUpDown)
        case .fallingDiagonal: c = Self.resize(.topLeft, .crosshair)
        case .risingDiagonal: c = Self.resize(.topRight, .crosshair)
        }
        c.set()
    }

    private enum Side { case left, top, topLeft, topRight }
    private static func resize(_ s: Side, _ old: NSCursor) -> NSCursor {
        guard #available(macOS 15.0, *) else { return old }
        let p: NSCursor.FrameResizePosition
        switch s { case .left: p = .left; case .top: p = .top; case .topLeft: p = .topLeft; case .topRight: p = .topRight }
        return .frameResize(position: p, directions: .all)
    }

    override func keyDown(with e: NSEvent) { if !handle(e) { NSSound.beep() } }
    override func performKeyEquivalent(with e: NSEvent) -> Bool { handle(e) }

    private func handle(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])
        let ch = e.charactersIgnoringModifiers?.lowercased() ?? ""
        if let t = typing {
            guard mods == .command || mods == [.command, .shift] else { return false }
            switch ch {                                      // there is no Edit menu to do this
            case "\r", "\u{3}": core.finishText(keep: true)
            case "v": t.pasteAsPlainText(nil)
            case "c": t.copy(nil)
            case "x": t.cut(nil)
            case "a": t.selectAll(nil)
            case "z": if mods.contains(.shift) { t.undoManager?.redo() } else { t.undoManager?.undo() }
            default: return false
            }
            return true
        }
        if mods == [.command, .shift], ch == "z" { core.key(.redo); return true }
        if mods == .command {
            switch ch {
            case "z": core.key(.undo)
            case "y": core.key(.redo)
            case "c": core.key(.copy)
            case "s": core.key(.save)
            case "a": core.key(.selectAll)
            default: return false
            }
            return true
        }
        guard mods.isDisjoint(with: [.command, .control, .option]) else { return false }
        let resize = mods.contains(.shift)
        switch e.keyCode {
        case 53: core.key(.escape)
        case 36, 76: core.key(.enter)
        case 123: core.key(.arrow(dx: -1, dy: 0, resize: resize))
        case 124: core.key(.arrow(dx: 1, dy: 0, resize: resize))
        case 125: core.key(.arrow(dx: 0, dy: 1, resize: resize))
        case 126: core.key(.arrow(dx: 0, dy: -1, resize: resize))
        case 116: core.key(.pageUp)
        case 121: core.key(.pageDown)
        case 115: core.key(.home)
        case 119: core.key(.end)
        case 8: core.key(.color)                          // the C key, whatever input method is active
        default: return false
        }
        showPointer()
        return true
    }
}

/// Takes the keyboard without making Sidesnip the active app, so the program below keeps its state.
private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

/// The windows of one capture, one per display.
final class OverlayWindows {
    let core: Overlay
    private var panels: [NSPanel] = []

    init(core: Overlay) {
        self.core = core
        let top = CGDisplayBounds(CGMainDisplayID()).height
        for m in core.monitors {
            let r = NSRect(x: m.frame.minX, y: top - m.frame.maxY, width: m.frame.width, height: m.frame.height)
            let p = OverlayPanel(contentRect: r, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = false
            p.hasShadow = false
            p.isOpaque = true
            p.backgroundColor = .black
            p.animationBehavior = .none
            p.level = .screenSaver
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            p.title = "Sidesnip 截图"
            let v = OverlayView(core: core, monitor: m)
            p.contentView = v
            p.setFrame(r, display: true)
            p.initialFirstResponder = v
            panels.append(p)
        }
        core.onChange = { [weak self] in
            self?.updateLevel()
            self?.views.forEach { $0.refresh() }
        }
        core.typed = { [weak self] in self?.views.lazy.compactMap(\.typedText).first ?? "" }
        core.onWarp = { CGWarpMouseCursorPosition($0) }
    }

    func show() {
        for p in panels { p.orderFrontRegardless() }
        takeKeyboard()
        NSCursor.crosshair.set()
    }

    /// The display with the mouse gets the keys.
    func takeKeyboard() {
        let m = core.monitor(at: core.cur).id
        let p = panels[core.monitors.firstIndex { $0.id == m } ?? 0]
        p.makeKeyAndOrderFront(nil)
        p.makeFirstResponder(p.contentView)
    }

    private var views: [OverlayView] { panels.compactMap { $0.contentView as? OverlayView } }
    private var behind = false

    /// Below menus and dialogs while the save dialog is open.
    func setBehind(_ b: Bool) { behind = b; updateLevel() }

    /// While typing, just above the menu bar and the Dock, so that the list of an input method is not hidden.
    private func updateLevel() {
        let l: NSWindow.Level = behind ? .floating : core.typing != nil ? NSWindow.Level(NSWindow.Level.statusBar.rawValue + 1) : .screenSaver
        for p in panels where p.level != l { p.level = l }
    }

    func close() {
        for p in panels { p.orderOut(nil); p.close() }
        panels = []
        NSCursor.arrow.set()
    }
}
