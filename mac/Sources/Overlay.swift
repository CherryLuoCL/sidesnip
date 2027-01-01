import AppKit

enum Outcome { case cancel, copy, save, long }

/// The state of one capture: picking a region, changing it, the toolbar, annotations and undo. No windows here, so tests can drive it directly.
/// All coordinates are global points, y down (see `Monitor`); regions always lie on whole pixels.
final class Overlay {
    enum Mode { case pick, drag, ready, move, resize, draw, shift, stretch }
    enum Key: Equatable { case escape, enter, copy, save, selectAll, undo, redo, color, pageUp, pageDown, home, end, arrow(dx: CGFloat, dy: CGFloat, resize: Bool) }
    enum Pointer { case arrow, hand, cross, move, horizontal, vertical, fallingDiagonal, risingDiagonal, text }
    struct Button { let id: String; let tip: String; let rect: CGRect; var arg = 0 }

    let monitors: [Monitor]
    let desk: CGRect                                    // around all monitors
    private let windows: [CGRect]

    private(set) var mode = Mode.pick
    private(set) var sel = CGRect.zero, hover = CGRect.zero
    private(set) var cur: CGPoint
    private(set) var pointer = Pointer.cross
    private(set) var tool = Tool.none
    private(set) var size: Int, color: Int
    private(set) var buttons: [Button] = [], separators: [CGFloat] = []
    private(set) var bar = CGRect.zero, sub = CGRect.zero
    private(set) var hot: Int?                          // index of the button under the pointer
    private(set) var toast: String?
    var busy = false                                    // a dialog is open on top
    private var down = CGPoint.zero, downSel = CGRect.zero, edges: Edges = []
    private var ended = false

    private(set) var marks: [Mark] = [] { didSet { marksVersion += 1 } }
    private(set) var marksVersion = 0                   // so that views redraw them only when they changed
    private(set) var live: Mark?                        // being drawn now
    private(set) var chosen: Mark?                      // the shape that was drawn or pressed last; its frame stays
    private(set) var shown: Mark?                       // the shape under the pointer, which shows its frame too
    private(set) var typing: CGPoint?                   // top left of the open text box
    // Undo keeps the whole list of marks before each change, so it also takes back moving and stretching.
    private var past: [[Mark]] = [], future: [[Mark]] = []
    private var held: Mark?, heldAt = 0                 // placed mark that is being dragged, as it was before; its place in the list
    private(set) lazy var mosaic = long.map { Mosaic([(image: $0.image, scale: $0.scale, at: .zero)]) }
        ?? Mosaic(monitors.map { (image: $0.image, scale: $0.scale, at: $0.frame.origin) })
    var canUndo: Bool { !past.isEmpty || typing != nil }

    // Editing a finished long screenshot: the picture is taller than the screen and scrolls inside the region.
    // Annotations then have coordinates in the picture (points from its top left corner), otherwise global ones.
    let long: Shot?
    private(set) var scroll: CGFloat = 0
    private var longHeight: CGFloat { long.map { CGFloat($0.image.height) / $0.scale } ?? 0 }
    /// Where the origin of the annotations is on screen.
    var origin: CGPoint { long == nil ? .zero : CGPoint(x: sel.minX, y: sel.minY - scroll) }
    func toPicture(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - origin.x, y: p.y - origin.y) }

    var onChange: () -> Void = {}
    /// For .save the answer says whether the file was saved; if not, editing goes on. Ignored for the others.
    var onEnd: (Outcome) -> Bool = { _ in true }
    var onCopyColor: (String) -> Void = { _ in }
    var onWarp: (CGPoint) -> Void = { _ in }
    var typed: () -> String = { "" }                    // what is in the text box

    init(monitors: [Monitor], windows: [CGRect], pointer p: CGPoint, size: Int = 0, color: Int = 0, long: Shot? = nil, longRegion: CGRect = .zero) {
        self.long = long
        self.monitors = monitors
        self.windows = windows
        desk = monitors.reduce(CGRect.null) { $0.union($1.frame) }
        cur = p
        self.size = (0..<3).contains(size) ? size : 0
        self.color = Theme.palette.indices.contains(color) ? color : 0
        if let long {
            sel = CGRect(origin: longRegion.origin, size: CGSize(width: longRegion.width, height: min(longRegion.height, CGFloat(long.image.height) / long.scale)))
            mode = .ready
            relayout(); updatePointer()
        } else { updateHover() }
    }

    func scroll(to y: CGFloat) {
        guard let long, mode == .ready, !busy, !ended else { return }
        let y = (max(0, min(longHeight - sel.height, y)) * long.scale).rounded() / long.scale
        if y == scroll { return }
        commitText()
        scroll = y
        marksVersion += 1
        updateShown(); updatePointer(); onChange()
    }

    /// The visible part of the long picture, in its pixels, and the scroll bar on screen.
    var longPart: CGRect {
        guard let long else { return .zero }
        return CGRect(x: 0, y: (scroll * long.scale).rounded(), width: CGFloat(long.image.width), height: (sel.height * long.scale).rounded())
    }
    var scrollBar: CGRect {
        guard long != nil, longHeight > sel.height else { return .zero }
        let h = max(30, sel.height * sel.height / longHeight)
        return CGRect(x: sel.maxX - 9, y: sel.minY + (sel.height - h) * scroll / (longHeight - sel.height), width: 6, height: h)
    }

    /// What is shown bright and framed now.
    var region: CGRect { mode == .pick || (mode == .drag && sel.isEmpty) ? hover : sel }
    var picking: Bool { mode == .pick || mode == .drag }

    // MARK: geometry

    func monitor(at p: CGPoint) -> Monitor {
        func distance(_ r: CGRect) -> CGFloat { hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY)) }
        return monitors.first { $0.frame.contains(p) } ?? monitors.min { distance($0.frame) < distance($1.frame) }!
    }

    /// The nearest pixel border. The pointer stops just short of the right and bottom edge of the screen, so those attract.
    private func snap(_ p: CGPoint) -> CGPoint {
        let m = monitor(at: p), f = m.frame
        func one(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
            if v >= hi - 1 && v <= hi { return hi }
            return ((v - lo) * m.scale).rounded() / m.scale + lo
        }
        return CGPoint(x: one(p.x, f.minX, f.maxX), y: one(p.y, f.minY, f.maxY))
    }

    /// How far the pointer went since the button was pressed, in whole pixels.
    private func moved(to p: CGPoint) -> CGPoint {
        let s = monitor(at: down).scale
        return CGPoint(x: ((p.x - down.x) * s).rounded() / s, y: ((p.y - down.y) * s).rounded() / s)
    }

    private func updateHover() {
        let m = monitor(at: cur)
        let r = WindowFinder.at(cur, in: windows, monitor: m.frame).intersection(desk)
        let a = CGPoint(x: (r.minX * m.scale).rounded() / m.scale, y: (r.minY * m.scale).rounded() / m.scale)
        let b = CGPoint(x: (r.maxX * m.scale).rounded() / m.scale, y: (r.maxY * m.scale).rounded() / m.scale)
        hover = r.isEmpty ? m.frame : CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }

    private func hitEdges(_ p: CGPoint) -> Edges {
        let t: CGFloat = 7
        guard sel.insetBy(dx: -t, dy: -t).contains(p) else { return [] }
        var e: Edges = []
        if abs(p.x - sel.minX) <= t { e.insert(.left) } else if abs(p.x - sel.maxX) <= t { e.insert(.right) }
        if abs(p.y - sel.minY) <= t { e.insert(.top) } else if abs(p.y - sel.maxY) <= t { e.insert(.bottom) }
        return e
    }

    // MARK: toolbar

    /// 48 high, a button every 48, separators 17 wide.
    private func relayout() {
        buttons = []; separators = []
        bar = .zero; sub = .zero
        guard mode == .ready else { return }
        let m = monitor(at: CGPoint(x: min(sel.maxX, desk.maxX) - 1, y: min(sel.maxY, desk.maxY) - 1)), mon = m.frame
        var defs = [
            ("rect", "矩形"), ("ellipse", "椭圆"), ("arrow", "箭头"), ("pen", "画笔"),
            ("mosaic", "马赛克"), ("text", "文字"), ("|", ""),
            ("long", "长截图"), ("undo", "撤销 ⌘Z"), ("save", "保存 ⌘S"), ("|", ""),
            ("cancel", "取消 Esc"), ("ok", "完成 Enter"),
        ]
        if long != nil { defs.removeAll { $0.0 == "long" } }
        let b: CGFloat = 48, pad: CGFloat = 4, sep: CGFloat = 17, gap: CGFloat = 15, c: CGFloat = 32
        let w = defs.reduce(2 * pad) { $0 + ($1.0 == "|" ? sep : b) }
        let colors = tool != .mosaic, rows = tool != .none
        let subSize = CGSize(width: 2 * pad + 3 * c + (colors ? sep + CGFloat(Theme.palette.count) * c : 0), height: c + 2 * pad)
        let need = b + gap + (rows ? subSize.height + 2 * pad : 0)
        var y: CGFloat, below = true
        if sel.maxY + need <= mon.maxY { y = sel.maxY + gap }
        else if sel.minY - need >= mon.minY + m.notch { y = sel.minY - gap - b; below = false }
        else { y = min(sel.maxY, mon.maxY) - gap - b; below = false }
        let x = max(mon.minX + pad, min(sel.maxX, mon.maxX - pad) - w)
        // On whole pixels, or every line in the toolbar would be blurred.
        let at = CGPoint(x: (x * m.scale).rounded() / m.scale, y: (y * m.scale).rounded() / m.scale)
        bar = CGRect(origin: at, size: CGSize(width: w, height: b))
        var cx = at.x + pad
        for d in defs {
            if d.0 == "|" { separators.append(cx + 8); cx += sep; continue }
            buttons.append(Button(id: d.0, tip: d.1, rect: CGRect(x: cx, y: at.y, width: b, height: b)))
            cx += b
        }
        guard rows else { return }
        sub = CGRect(origin: CGPoint(x: at.x, y: below ? bar.maxY + 2 * pad : bar.minY - 2 * pad - subSize.height), size: subSize)
        func cell(_ id: String, _ i: Int, _ left: CGFloat) {
            buttons.append(Button(id: id, tip: "", rect: CGRect(x: sub.minX + pad + left + CGFloat(i) * c, y: sub.minY + pad, width: c, height: c), arg: i))
        }
        for i in 0..<3 { cell("size", i, 0) }
        if colors { for i in Theme.palette.indices { cell("color", i, 3 * c + sep) } }
    }

    private func button(at p: CGPoint) -> Int? { buttons.firstIndex { $0.rect.contains(p) } }

    func center(of id: String, _ arg: Int = 0) -> CGPoint? {
        buttons.first { $0.id == id && $0.arg == arg }.map { CGPoint(x: $0.rect.midX, y: $0.rect.midY) }
    }

    func isOn(_ b: Button) -> Bool { b.id == tool.rawValue || (b.id == "size" && b.arg == size) || (b.id == "color" && b.arg == color) }

    private func press(_ b: Button) {
        switch b.id {
        case "size": size = b.arg
        case "color": color = b.arg
        case "save": end(.save)
        case "cancel": end(.cancel)
        case "ok": end(.copy)
        case "undo": undo()
        case "long": end(.long)
        default:
            guard let t = Tool(rawValue: b.id) else { return }
            commitText()
            tool = tool == t ? .none : t
            chosen = nil; shown = nil
            relayout()
        }
    }

    // MARK: annotations

    private func remember() { past.append(marks); future = [] }

    private func undo() {
        if typing != nil { dropText() } else { travel(&past, &future) }
    }

    private func travel(_ from: inout [[Mark]], _ to: inout [[Mark]]) {
        guard let there = from.popLast() else { return }
        to.append(marks)
        marks = there
        chosen = nil; shown = nil
    }

    /// Shapes can only be picked up while a shape tool is chosen, so that pen, mosaic and text can work on top of them.
    private var canPick: Bool { tool == .rect || tool == .ellipse || tool == .arrow }

    /// Where the dots of a shape may be, in the coordinates of the annotations: the region, or all of a long picture.
    var area: CGRect { long == nil ? sel : CGRect(x: 0, y: 0, width: long.map { CGFloat($0.image.width) / $0.scale } ?? 0, height: longHeight) }

    /// The shape under the pointer and what would be pulled there: one of its dots, else all of it.
    /// The chosen shape is taken anywhere in its frame, the others from their frame to their line.
    private func grab(_ screen: CGPoint) -> (index: Int, sides: Edges)? {
        guard let g = find(toPicture(screen)) else { return nil }
        // A dot at the edge of the region reaches a little beyond it.
        return sel.contains(screen) || g.sides != .whole && sel.insetBy(dx: -Mark.reach, dy: -Mark.reach).contains(screen) ? g : nil
    }

    private func find(_ p: CGPoint) -> (index: Int, sides: Edges)? {
        guard canPick else { return nil }
        func at(_ m: Mark) -> Edges {
            let e = m.handle(at: p, in: area)
            return !e.isEmpty ? e : m.takes(p, in: area) ? .whole : []
        }
        let mine = chosen.flatMap { c in marks.firstIndex { $0 === c } }
        if let mine, case let e = at(marks[mine]), !e.isEmpty { return (mine, e) }
        for i in marks.indices.reversed() where marks[i].stretchy { if case let e = at(marks[i]), !e.isEmpty { return (i, e) } }
        if let mine, marks[mine].inFrame(p, in: area) { return (mine, .whole) }
        return nil
    }

    /// A frame is visible exactly where pressing would take the shape, and around the chosen one.
    private func updateShown() {
        shown = bar.contains(cur) || sub.contains(cur) ? nil : grab(cur).map { marks[$0.index] }
    }

    private func startStretch(_ p: CGPoint) -> Bool {
        guard let g = grab(p) else { return false }
        edges = g.sides; heldAt = g.index; held = marks[g.index]; chosen = held; shown = held
        mode = .stretch
        return true
    }

    /// Puts a changed copy in place of the mark being dragged; the first change goes into the undo list.
    private func replaceHeld(_ m: Mark) {
        if marks[heldAt] === held { remember() }
        marks[heldAt] = m
    }

    private func newMark(_ p: CGPoint, _ t: Tool, text: String = "") -> Mark {
        Mark(tool: t, color: Theme.palette[color], size: size, points: [toPicture(t == .pen || t == .mosaic ? p : snap(p))], text: text)
    }

    /// Places what was typed; an empty box just disappears.
    func commitText() {
        guard let at = typing else { return }
        var t = typed()
        while let c = t.last, c.isWhitespace { t.removeLast() }
        typing = nil
        if !t.isEmpty { remember(); marks.append(newMark(at, .text, text: t)) }
    }

    func dropText() { typing = nil }

    /// From the text box: ⌘Enter places it, Esc throws it away.
    func finishText(keep: Bool) {
        if keep { commitText() } else { dropText() }
        onChange()
    }

    // MARK: input

    func mouseDown(_ p: CGPoint, clicks: Int = 1) {
        guard !busy, !ended else { return }
        cur = p; toast = nil; down = p
        defer { if !ended { onChange() } }
        if mode == .pick { mode = .drag; sel = .zero; return }
        guard mode == .ready else { return }
        if let i = button(at: p) { press(buttons[i]); return }
        if bar.contains(p) || sub.contains(p) { return }
        if typing != nil { commitText(); return }
        let inside = sel.contains(p)
        if tool != .none {
            if startStretch(p) { return }
            chosen = nil; shown = nil                   // pressed elsewhere
            if !inside { return }
            if let i = marks.lastIndex(where: { $0.grip.contains(toPicture(p)) }) {        // drag a text that was already placed
                held = marks[i]; heldAt = i; mode = .shift
                return
            }
            if tool == .text { typing = snap(p); return }
            live = newMark(p, tool); mode = .draw
            return
        }
        if inside && clicks == 2 { end(.copy); return }
        if long != nil { return }
        edges = hitEdges(p); downSel = sel
        if !edges.isEmpty { mode = .resize } else if inside { mode = .move }
        else if marks.isEmpty { mode = .drag; sel = .zero } else { return }      // do not lose the annotations
        relayout()
    }

    func rightDown(_ p: CGPoint) {
        guard !busy, !ended else { return }
        if long != nil { return }                       // too easy a way to lose a long capture
        cur = p; toast = nil
        if picking { end(.cancel); return }
        dropText()
        marks = []; past = []; future = []; chosen = nil; shown = nil; live = nil; held = nil
        mode = .pick; sel = .zero; tool = .none; hot = nil
        relayout(); updateHover(); updatePointer(); onChange()
    }

    func mouseMoved(_ p: CGPoint, shift: Bool = false) {
        guard !busy, !ended else { return }
        cur = p
        switch mode {
        case .pick: updateHover()
        case .drag:
            if !sel.isEmpty || abs(p.x - down.x) > 4 || abs(p.y - down.y) > 4 {
                let a = snap(down), b = snap(p), px = 1 / monitor(at: p).scale
                sel = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: max(px, abs(a.x - b.x)), height: max(px, abs(a.y - b.y))).intersection(desk)
            }
        case .move:
            let d = moved(to: p)
            sel.origin = CGPoint(x: max(desk.minX, min(desk.maxX - downSel.width, downSel.minX + d.x)),
                                 y: max(desk.minY, min(desk.maxY - downSel.height, downSel.minY + d.y)))
        case .resize:
            let d = moved(to: p), px = 1 / monitor(at: down).scale
            func pull(_ lo: CGFloat, _ hi: CGFloat, _ by: CGFloat, _ first: Bool, _ second: Bool, _ from: CGFloat, _ to: CGFloat) -> (CGFloat, CGFloat) {
                // The pressed point is a little off the edge, so clamp rather than letting the edge leave the screen.
                let a = max(from, min(to, first ? lo + by : lo)), b = max(from, min(to, second ? hi + by : hi))
                let l = min(a, b), h = max(a, b)
                return h - l >= px ? (l, h) : l + px <= to ? (l, l + px) : (to - px, to)
            }
            let (l, r) = pull(downSel.minX, downSel.maxX, d.x, edges.contains(.left), edges.contains(.right), desk.minX, desk.maxX)
            let (t, b) = pull(downSel.minY, downSel.maxY, d.y, edges.contains(.top), edges.contains(.bottom), desk.minY, desk.maxY)
            sel = CGRect(x: l, y: t, width: r - l, height: b - t)
        case .draw:
            guard let m = live else { return }
            if m.tool == .pen || m.tool == .mosaic { m.add(toPicture(p)); break }
            var to = p
            if shift && m.tool != .arrow {              // square, circle
                let d = max(abs(p.x - down.x), abs(p.y - down.y))
                to = CGPoint(x: down.x + (p.x < down.x ? -d : d), y: down.y + (p.y < down.y ? -d : d))
            }
            live = m.with([m.points[0], toPicture(snap(to))])
        case .shift:
            guard let h = held else { return }
            let d = moved(to: p)
            if d == .zero && marks[heldAt] === h { return }
            replaceHeld(h.with([CGPoint(x: h.points[0].x + d.x, y: h.points[0].y + d.y)]))
        case .stretch:
            guard let h = held else { return }
            let d = moved(to: p)
            if d == .zero && marks[heldAt] === h { return }
            let m = h.stretched(edges, by: d)
            replaceHeld(m)
            chosen = m; shown = m
        case .ready:
            let was = hot, wasShown = shown
            hot = button(at: p)
            updateShown()
            updatePointer()
            if hot == was && shown === wasShown { return }      // nothing visible changed
        }
        updatePointer()
        onChange()
    }

    func mouseUp(_ p: CGPoint) {
        guard !busy, !ended else { return }
        switch mode {
        case .drag:
            if sel.isEmpty { cur = p; updateHover(); sel = hover }      // plain click: take the suggested window
        case .move, .resize: break
        case .shift, .stretch: held = nil
        case .draw:
            if let m = live, m.worth {
                remember(); marks.append(m)
                if m.stretchy { chosen = m }
            }
            live = nil
        default: return
        }
        mode = .ready; hot = nil
        relayout(); updatePointer(); onChange()
    }

    private func updatePointer() {
        switch mode {
        case .pick, .drag: pointer = .cross
        case .move: pointer = .move
        case .resize, .stretch: pointer = Self.pointer(for: edges)
        case .draw: pointer = .cross
        case .shift: pointer = .move
        case .ready:
            if hot != nil { pointer = .hand }
            else if bar.contains(cur) || sub.contains(cur) { pointer = .arrow }
            else if let g = grab(cur) { pointer = Self.pointer(for: g.sides) }
            else if tool != .none {
                pointer = !sel.contains(cur) ? .arrow : marks.contains { $0.grip.contains(toPicture(cur)) } ? .move : tool == .text ? .text : .cross
            }
            else if long != nil { pointer = .arrow }
            else {
                let e = hitEdges(cur)
                pointer = !e.isEmpty ? Self.pointer(for: e) : sel.contains(cur) ? .move : .cross
            }
        }
    }

    private static func pointer(for e: Edges) -> Pointer {
        if e == .whole { return .move }
        if e == .tail || e == .tip { return .hand }
        if e == [.left, .top] || e == [.right, .bottom] { return .fallingDiagonal }
        if e == [.right, .top] || e == [.left, .bottom] { return .risingDiagonal }
        return e.isDisjoint(with: [.left, .right]) ? .vertical : .horizontal
    }

    /// Side button while the overlay is up: finish if a region is chosen, otherwise leave.
    func sideButton() {
        if mode == .ready { end(.copy) } else if mode == .pick { end(.cancel) }
    }

    func key(_ k: Key) {
        guard !busy, !ended, typing == nil else { return }
        let ready = mode == .ready
        switch k {
        case .escape: end(.cancel)
        case .enter, .copy: if ready { end(.copy) }
        case .save: if ready { end(.save) }
        case .selectAll:
            guard long == nil, mode == .pick || ready && marks.isEmpty else { return }
            sel = monitor(at: cur).frame; mode = .ready; hot = nil
            relayout(); updatePointer(); onChange()
        case .undo, .redo:
            guard ready else { return }
            if k == .undo { undo() } else { travel(&future, &past) }
            updateShown(); updatePointer(); onChange()
        case .color:
            guard mode == .pick else { return }
            let hex = colorText
            onCopyColor(hex)
            toast = "已复制 \(hex)"
            onChange()
        case .pageUp: scroll(to: scroll - sel.height + 60)
        case .pageDown: scroll(to: scroll + sel.height - 60)
        case .home: scroll(to: 0)
        case .end: scroll(to: longHeight)
        case let .arrow(dx, dy, resize):
            if long != nil { scroll(to: scroll + dy * 80); return }
            let s = monitor(at: ready ? CGPoint(x: sel.midX, y: sel.midY) : cur).scale, x = dx / s, y = dy / s
            if mode == .pick {
                let p = CGPoint(x: cur.x + x, y: cur.y + y)
                guard monitors.contains(where: { $0.frame.contains(p) }) else { return }
                onWarp(p)
                mouseMoved(p)
            } else if ready {
                var n = sel
                if resize { n.size = CGSize(width: max(1 / s, n.width + x), height: max(1 / s, n.height + y)) }
                else { n.origin.x += x; n.origin.y += y }
                guard desk.contains(n) else { return }
                sel = n
                relayout(); updatePointer(); onChange()
            }
        }
    }

    func end(_ o: Outcome) {
        guard !ended, !busy else { return }
        if o != .cancel { commitText() }
        if o == .save {
            busy = true                                 // stay open: cancelling the dialog returns to editing
            let saved = onEnd(.save)
            busy = false
            ended = saved
            return
        }
        ended = true
        _ = onEnd(o)
    }

    // MARK: picture

    /// The region in pixels; also the size of the finished picture.
    var pixelSize: (Int, Int) {
        if let long { return (long.image.width, long.image.height) }
        let r = region, s = outputScale(r)
        return (Int((r.width * s).rounded()), Int((r.height * s).rounded()))
    }

    private func outputScale(_ r: CGRect) -> CGFloat { monitors.filter { $0.frame.intersects(r) }.map(\.scale).max() ?? 1 }

    /// The finished picture: the region at full resolution with the annotations, and nothing else.
    func result() -> Shot? {
        guard let base = long ?? plainResult() else { return nil }
        if marks.isEmpty { return base }
        let w = base.image.width, h = base.image.height
        guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: base.image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        g.draw(base.image, in: CGRect(x: 0, y: 0, width: w, height: h))
        g.translateBy(x: 0, y: CGFloat(h))
        g.scaleBy(x: base.scale, y: -base.scale)
        if long == nil { g.translateBy(x: -sel.minX, y: -sel.minY) }
        paintMarks(g, scale: base.scale)
        return g.makeImage().map { Shot(image: $0, scale: base.scale) }
    }

    /// The chosen region as it was on screen. Across displays the sharpest one sets the scale.
    private func plainResult() -> Shot? {
        let touched = monitors.filter { $0.frame.intersects(sel) }
        guard let first = touched.first else { return nil }
        if touched.count == 1, first.frame.contains(sel) {
            let r = CGRect(x: ((sel.minX - first.frame.minX) * first.scale).rounded(), y: ((sel.minY - first.frame.minY) * first.scale).rounded(),
                           width: (sel.width * first.scale).rounded(), height: (sel.height * first.scale).rounded())
            return first.image.cropping(to: r).map { Shot(image: $0, scale: first.scale) }
        }
        let s = outputScale(sel), (w, h) = pixelSize
        guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: first.image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        g.setFillColor(CGColor(gray: 0, alpha: 1))
        g.fill(CGRect(x: 0, y: 0, width: w, height: h))
        for m in touched {
            g.interpolationQuality = m.scale == s ? .none : .high
            g.draw(m.image, in: CGRect(x: (m.frame.minX - sel.minX) * s, y: (sel.maxY - m.frame.maxY) * s, width: m.frame.width * s, height: m.frame.height * s))
        }
        return g.makeImage().map { Shot(image: $0, scale: s) }
    }

    /// The colour under the pointer as sRGB, the way web pages and design tools write it.
    var colorText: String {
        let m = monitor(at: cur)
        let x = min(m.image.width - 1, max(0, Int((cur.x - m.frame.minX) * m.scale))), y = min(m.image.height - 1, max(0, Int((cur.y - m.frame.minY) * m.scale)))
        var px = [UInt8](repeating: 0, count: 4)
        if let one = m.image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) {
            px.withUnsafeMutableBytes {
                CGContext(data: $0.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
        }
        return String(format: "#%02X%02X%02X", px[0], px[1], px[2])
    }
}
