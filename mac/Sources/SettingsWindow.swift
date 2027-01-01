import AppKit

/// Colours of the settings window, the same as on Windows, in light and dark mode.
enum Look {
    private static func pair(_ light: Int, _ dark: Int) -> NSColor {
        func c(_ v: Int) -> NSColor { NSColor(srgbRed: CGFloat(v >> 16) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
        return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? c(dark) : c(light) }
    }
    static let back = pair(0xF5F5F7, 0x1E1E20), card = pair(0xFFFFFF, 0x2A2A2D), edge = pair(0xE6E6EA, 0x38383C), line = pair(0xECECEF, 0x3A3A3E)
    static let text = pair(0x1D1D1F, 0xF5F5F7), soft = pair(0x76767C, 0xA0A0A6), accent = pair(0x1677FF, 0x2F8BFF), bad = pair(0xD70015, 0xFF6961)
    static let field = pair(0xEFEFF2, 0x3A3A3E), fieldHot = pair(0xE5E5EA, 0x46464B), knob = pair(0xFFFFFF, 0x6A6A70), good = pair(0x248A3D, 0x30D158)
}

/// A plain area, perhaps with a border and round corners.
private final class Area: NSView {
    private let fill: NSColor, border: NSColor?
    init(_ fill: NSColor, border: NSColor? = nil, radius: CGFloat = 0) {
        self.fill = fill; self.border = border
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = radius > 0
        if border != nil { layer?.borderWidth = 1 }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = fill.cgColor; layer?.borderColor = border?.cgColor }
}

/// The shortcut as single keys. A click waits for a new one, the cross switches it off.
final class KeyField: NSView {
    var combo: Combo? { didSet { if combo != oldValue { describe() } } }
    /// Nil switches the shortcut off. Returns false when the system refuses it.
    var onCombo: (Combo?) -> Bool = { _ in true }
    /// The present shortcut rests while waiting, so that it can be pressed too.
    var onRecording: (Bool) -> Void = { _ in }
    /// What is wrong, or nil.
    var onSay: (String?) -> Void = { _ in }
    private(set) var waiting = false { didSet { describe() } }
    private var held: NSEvent.ModifierFlags = []
    private var hot = false { didSet { needsDisplay = true } }
    private var monitor: Any?

    init() { super.init(frame: .zero); setAccessibilityElement(true); setAccessibilityRole(.button); describe() }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize { NSSize(width: 196, height: 32) }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func accessibilityPerformPress() -> Bool { waiting ? stop() : record(); return true }

    private func describe() {
        setAccessibilityLabel("截图快捷键")
        setAccessibilityValue(waiting ? "请按下新的组合键" : combo?.text ?? "未设置")
        toolTip = waiting ? nil : combo == nil ? "点一下设置快捷键" : "点一下再按新的组合键"
        needsDisplay = true
    }

    private var cross: CGRect { CGRect(x: bounds.maxX - 30, y: 0, width: 30, height: bounds.height) }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        if waiting { stop(); return }
        if combo != nil && cross.contains(convert(e.locationInWindow, from: nil)) { choose(nil) } else { record() }
    }
    override func keyDown(with e: NSEvent) { if e.keyCode == 49 || e.keyCode == 36 { record() } else { super.keyDown(with: e) } }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        super.updateTrackingAreas()
    }
    override func mouseEntered(with e: NSEvent) { hot = true }
    override func mouseExited(with e: NSEvent) { hot = false }

    /// Waits for the next key.
    func record() {
        if waiting { return }
        held = []
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] e in
            guard let self else { return e }
            if e.type == .keyDown { pressed(e); return nil }
            held = e.modifierFlags.intersection(Combo.all); needsDisplay = true
            return e
        }
        waiting = true
        onSay(nil); onRecording(true)
    }

    func stop() {
        guard waiting else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil; waiting = false
        onSay(nil); onRecording(false)
    }

    func pressed(_ e: NSEvent) {
        let c = Combo(e)
        if c.code == 53 && c.mods.isEmpty { stop(); return }          // Esc
        if let p = c.problem { onSay(p); return }                     // keep waiting for a better one
        stop()
        choose(c)
    }

    private func choose(_ c: Combo?) {
        if onCombo(c) { combo = c; onSay(nil) } else { onSay("系统不接受 \(c?.text ?? "")，请换一个") }
    }

    override func draw(_ dirty: NSRect) {
        let r = bounds.insetBy(dx: 2, dy: 2), shape = NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8)
        (waiting ? Look.card : hot ? Look.fieldHot : Look.field).setFill(); shape.fill()
        if waiting {
            Look.accent.withAlphaComponent(0.25).setStroke(); shape.lineWidth = 3; shape.stroke()
            Look.accent.setStroke(); shape.lineWidth = 1; shape.stroke()
        }
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        func write(_ s: String, _ font: NSFont, _ color: NSColor, in box: CGRect) {
            let t = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color]), z = t.size()
            t.draw(at: CGPoint(x: (box.midX - z.width / 2).rounded(), y: (box.midY - z.height / 2).rounded()))
        }
        var caps = waiting ? (held.isEmpty ? [] : Combo(code: 0, mods: held).caps.dropLast() + ["…"]) : combo?.caps ?? []
        if caps.isEmpty { write(waiting ? "请按下新的组合键" : "点这里设置", .systemFont(ofSize: 13), Look.soft, in: bounds); return }
        var x = r.minX + 7
        let room = r.width - 14 - (waiting ? 0 : 20), h: CGFloat = 20, y = ((bounds.height - h) / 2).rounded()
        func wide(_ c: String) -> CGFloat { max(h + 2, ceil((c as NSString).size(withAttributes: [.font: font]).width) + 12) }
        if caps.reduce(-5, { $0 + wide($1) + 5 }) > room { caps = [caps.joined()] }
        for c in caps {
            let box = CGRect(x: x, y: y, width: wide(c), height: h)
            NSColor.black.withAlphaComponent(0.16).setFill(); NSBezierPath(roundedRect: box.offsetBy(dx: 0, dy: 1), xRadius: 5, yRadius: 5).fill()
            Look.knob.setFill(); NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
            write(c, font, Look.text, in: box)
            x += box.width + 5
        }
        if !waiting {
            let p = NSBezierPath(), m = CGPoint(x: bounds.maxX - 17, y: bounds.midY)
            p.move(to: CGPoint(x: m.x - 3.5, y: m.y - 3.5)); p.line(to: CGPoint(x: m.x + 3.5, y: m.y + 3.5))
            p.move(to: CGPoint(x: m.x + 3.5, y: m.y - 3.5)); p.line(to: CGPoint(x: m.x - 3.5, y: m.y + 3.5))
            p.lineWidth = 1.5; p.lineCapStyle = .round
            (hot ? Look.text : Look.soft).setStroke(); p.stroke()
        }
    }
}

/// The settings, in groups of rows on rounded cards. Opens by itself on the first start and when something is missing. All changes
/// take effect at once. Permissions are asked for one at a time, only when they are needed, and after saying what for.
final class SettingsWindow: NSObject, NSWindowDelegate {
    struct State: Equatable {
        var screen = true, side = false, access = false, trigger = 4, combo: Combo? = .standard, autostart = Autostart.State.off
    }

    var onCapture: () -> Void = {}
    var onRestart: () -> Void = {}
    var onSide: (Bool) -> Void = { _ in }
    var onUseButton: (Int) -> Void = { _ in }
    var onAutostart: () -> Void = {}
    /// The system shows its own question only once, so after that the settings page is opened.
    var onAsk: (Permission, _ again: Bool) -> Void = { $1 ? $0.openSettings() : $0.request() }

    let window: NSWindow
    let keys = KeyField()
    private(set) var state = State()

    /// A title with a note below it and something to operate at the right.
    final class Row: NSStackView {
        let title = NSTextField(labelWithString: ""), note = NSTextField(wrappingLabelWithString: "")
        fileprivate let line = Area(Look.line)
        private let usual: String
        init(_ t: String, _ n: String, _ controls: [NSView]) {
            usual = n
            super.init(frame: .zero)
            title.stringValue = t; title.font = .systemFont(ofSize: 14); title.textColor = Look.text
            note.font = .systemFont(ofSize: 12); note.isSelectable = false
            say(nil)
            let words = NSStackView(views: [title, note])
            words.orientation = .vertical; words.alignment = .leading; words.spacing = 3
            words.setHuggingPriority(.defaultLow, for: .horizontal)
            note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            orientation = .horizontal; alignment = .centerY; spacing = 8; distribution = .fill
            edgeInsets = NSEdgeInsets(top: 11, left: 18, bottom: 11, right: 18)
            addArrangedSubview(words)
            setCustomSpacing(16, after: words)
            for c in controls { c.setContentHuggingPriority(.required, for: .horizontal); c.setContentCompressionResistancePriority(.required, for: .horizontal); addArrangedSubview(c) }
            line.translatesAutoresizingMaskIntoConstraints = false
            addSubview(line)
            NSLayoutConstraint.activate([line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18), line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
                                         line.topAnchor.constraint(equalTo: topAnchor), line.heightAnchor.constraint(equalToConstant: 1),
                                         words.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 12), heightAnchor.constraint(greaterThanOrEqualToConstant: 60)])
        }
        required init?(coder: NSCoder) { fatalError() }
        /// Nil brings the usual note back.
        func say(_ s: String?, bad: Bool = true) { note.stringValue = s ?? usual; note.textColor = s != nil && bad ? Look.bad : Look.soft }
    }

    let side = NSSwitch(), auto = NSSwitch()
    let which = NSSegmentedControl(labels: ["前侧键", "后侧键"], trackingMode: .selectOne, target: nil, action: nil)
    let message = NSTextField(wrappingLabelWithString: "")
    private(set) var screenRow: Row!, accessRow: Row!, comboRow: Row!, sideRow: Row!, whichRow: Row!, autoRow: Row!
    private var screenCard: NSView!, messageCard: NSView!, useBtn: NSButton!, screenBtn: NSButton!, screenLater: NSButton!, accessBtn: NSButton!
    private let all = NSStackView()
    private var asked = Set<String>(), later = false, lastSeen: Int?
    static let width: CGFloat = 540

    override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 400), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        window.title = "Sidesnip 设置"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.backgroundColor = Look.back
        window.titlebarAppearsTransparent = true

        func button(_ t: String, _ a: Selector) -> NSButton { let b = NSButton(title: t, target: self, action: a); b.bezelStyle = .rounded; return b }
        for (s, a, name) in [(side, #selector(sideSwitched), "鼠标侧键"), (auto, #selector(autoSwitched), "开机自动启动")] { s.target = self; s.action = a; s.setAccessibilityLabel(name) }
        which.target = self; which.action = #selector(picked); which.setAccessibilityLabel("触发按键")
        useBtn = button("改用它", #selector(useSeen)); useBtn.isHidden = true
        screenBtn = button("允许…", #selector(askScreen)); screenLater = button("以后再说", #selector(screenNotNow))
        accessBtn = button("允许…", #selector(askAccess))

        screenRow = Row("需要“屏幕录制”权限", "截图需要看到屏幕。只在你按下按键时读取，画面只留在这台电脑，不联网。", [screenLater, screenBtn])
        comboRow = Row("快捷键", "点一下再按新的组合键，按 Esc 取消", [keys])
        sideRow = Row("鼠标侧键", "按一下鼠标侧键就能截图", [side])
        accessRow = Row("侧键需要“辅助功能”权限", "只用来识别鼠标侧键，不记录键盘输入。不用侧键可以不开。", [button("以后再说", #selector(accessNotNow)), accessBtn])
        whichRow = Row("触发按键", "前侧键靠近鼠标头部", [useBtn, which])
        autoRow = Row("开机自动启动", "登录后在后台等待", [auto])

        let logo = NSImageView(image: NSImage(size: NSSize(width: 60, height: 60), flipped: false) { _ in Logo.icon(NSGraphicsContext.current!.cgContext, 60, margin: 40); return true })
        let name = NSTextField(labelWithString: "Sidesnip"), about = NSTextField(labelWithString: "截图和长截图 · 版本 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
        name.font = .systemFont(ofSize: 21, weight: .semibold); name.textColor = Look.text
        about.font = .systemFont(ofSize: 13); about.textColor = Look.soft
        let words = NSStackView(views: [name, about])
        words.orientation = .vertical; words.alignment = .leading; words.spacing = 3
        let now = button("立即截图", #selector(capture))
        now.bezelColor = Look.accent; now.controlSize = .large
        let top = NSStackView(views: [logo, words, NSView(), now])
        top.spacing = 14

        message.font = .systemFont(ofSize: 13); message.isSelectable = true
        let box = NSStackView(views: [message])
        box.edgeInsets = NSEdgeInsets(top: 12, left: 18, bottom: 12, right: 18)
        messageCard = card([box]); messageCard.isHidden = true
        screenCard = card([screenRow])
        let foot = NSTextField(wrappingLabelWithString: "只在你按下按键时读取屏幕，画面只留在这台电脑。\n程序不联网，也不会翻看你的文件和照片。")
        foot.font = .systemFont(ofSize: 12); foot.textColor = Look.soft; foot.isSelectable = false

        let shot = heading("截图"), start = heading("启动")
        all.orientation = .vertical; all.alignment = .leading; all.spacing = 8
        all.edgeInsets = NSEdgeInsets(top: 8, left: 24, bottom: 20, right: 24)
        all.translatesAutoresizingMaskIntoConstraints = false
        for v in [top, messageCard!, screenCard!, shot, card([comboRow, sideRow, accessRow, whichRow]), start, card([autoRow]), foot] {
            all.addArrangedSubview(v)
            if v !== shot && v !== start { v.widthAnchor.constraint(equalTo: all.widthAnchor, constant: -48).isActive = true }
        }
        all.setCustomSpacing(16, after: top)
        for c in all.arrangedSubviews where c is Area { all.setCustomSpacing(18, after: c) }
        let root = window.contentView!
        root.addSubview(all)
        NSLayoutConstraint.activate([all.leadingAnchor.constraint(equalTo: root.leadingAnchor), all.topAnchor.constraint(equalTo: root.topAnchor), all.widthAnchor.constraint(equalToConstant: Self.width)])

        keys.onSay = { [weak self] s in self?.comboRow.say(s); self?.fit() }
        show(State(), force: true)
        window.center()
    }

    private func heading(_ s: String) -> NSTextField {
        let t = NSTextField(labelWithString: s)
        t.font = .systemFont(ofSize: 13, weight: .semibold); t.textColor = Look.soft
        return t
    }

    private func card(_ rows: [NSView]) -> NSView {
        let a = Area(Look.card, border: Look.edge, radius: 12), s = NSStackView(views: rows)
        s.orientation = .vertical; s.spacing = 0; s.alignment = .leading
        s.translatesAutoresizingMaskIntoConstraints = false
        a.addSubview(s)
        NSLayoutConstraint.activate([s.leadingAnchor.constraint(equalTo: a.leadingAnchor), s.trailingAnchor.constraint(equalTo: a.trailingAnchor),
                                     s.topAnchor.constraint(equalTo: a.topAnchor), s.bottomAnchor.constraint(equalTo: a.bottomAnchor)])
        for r in rows { r.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true }
        (rows.first as? Row)?.line.isHidden = true
        return a
    }

    /// As tall as its content; the upper edge stays where it is.
    private func fit() {
        all.layoutSubtreeIfNeeded()
        let h = all.fittingSize.height, f = window.frame, to = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: Self.width, height: h)).size
        if abs(to.height - f.height) > 0.5 { window.setFrame(NSRect(x: f.minX, y: f.maxY - to.height, width: to.width, height: to.height), display: true) }
    }

    func open() {
        later = false
        show(state, force: true)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func update(_ s: State) { show(s, force: false) }

    private func show(_ s: State, force: Bool) {
        if s == state && !force { return }
        if s.screen && !state.screen { report("屏幕录制权限已经生效，可以截图了。", good: true) }
        state = s
        keys.combo = s.combo
        side.state = s.side ? .on : .off
        screenCard.isHidden = s.screen || later
        if asked.contains("screen") {
            screenRow.say("在系统设置里允许以后，重启一次 Sidesnip 才生效。", bad: false)
            screenLater.title = "打开系统设置"; screenBtn.title = "重启 Sidesnip"
        }
        accessRow.isHidden = !s.side || s.access
        whichRow.isHidden = !s.side
        let usual = s.trigger == 3 || s.trigger == 4
        which.segmentCount = usual ? 2 : 3
        if !usual { which.setLabel("编号 \(s.trigger)", forSegment: 2) }
        which.selectedSegment = s.trigger == 4 ? 0 : s.trigger == 3 ? 1 : 2
        let other = lastSeen.flatMap { $0 > 4 && $0 != s.trigger ? $0 : nil }
        useBtn.isHidden = other == nil
        whichRow.say(other.map { "刚才按的是编号 \($0) 的键" }, bad: false)
        auto.state = s.autostart == .off ? .off : .on
        autoRow.say(s.autostart == .needsApproval ? "需要在系统设置的“登录项”里允许" : nil)
        fit()
    }

    /// A side button went down. Only those with an unusual number need a choice.
    func seen(_ n: Int) { lastSeen = n; if n > 4 { show(state, force: true) } }

    func report(_ text: String, good: Bool) {
        message.stringValue = text
        message.textColor = good ? Look.good : Look.bad
        messageCard.isHidden = text.isEmpty
        fit()
    }

    func windowDidResignKey(_ n: Notification) { keys.stop() }
    func windowWillClose(_ n: Notification) { keys.stop(); report("", good: true) }

    private func ask(_ p: Permission, _ name: String) { onAsk(p, !asked.insert(name).inserted); show(state, force: true) }

    @objc private func capture() { onCapture() }
    @objc private func askScreen() { if asked.contains("screen") { onRestart() } else { ask(.screen, "screen") } }
    @objc private func screenNotNow() { if asked.contains("screen") { ask(.screen, "screen") } else { later = true; show(state, force: true) } }
    @objc private func askAccess() { ask(.accessibility, "access") }
    @objc private func accessNotNow() { onSide(false) }
    @objc private func sideSwitched() { onSide(side.state == .on) }
    @objc private func picked() { if which.selectedSegment < 2 { onUseButton(which.selectedSegment == 0 ? 4 : 3) } }
    @objc private func useSeen() { if let n = lastSeen { lastSeen = nil; onUseButton(n) } }
    @objc private func autoSwitched() { onAutostart() }

    /// For tests: presses the button with this title.
    func press(_ title: String) {
        func find(_ v: NSView) -> NSButton? { if v.isHidden { return nil }; if let b = v as? NSButton, b.title == title { return b }; return v.subviews.lazy.compactMap(find).first }
        find(all)?.performClick(nil)
    }
}
