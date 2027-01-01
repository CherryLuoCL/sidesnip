import AppKit

/// Permissions, the button number that really arrives and the keyboard shortcut. Opens by itself only when something is missing.
final class CheckWindow: NSObject, NSWindowDelegate {
    var onCapture: () -> Void = {}
    var onRestart: () -> Void = {}
    var onUseButton: (Int) -> Void = { _ in }
    /// Nil switches the shortcut off. Returns false when the system refuses it.
    var onCombo: (Combo?) -> Bool = { _ in true }
    var onRecording: (Bool) -> Void = { _ in }

    let window: NSWindow
    private let access = NSTextField(labelWithString: ""), screen = NSTextField(labelWithString: "")
    private let button = NSTextField(labelWithString: "还没有收到"), trigger = NSTextField(labelWithString: "")
    private let result = NSTextField(wrappingLabelWithString: "")
    private var accessBtn: NSButton!, screenBtn: NSButton!, useBtn: NSButton!
    private let keys = NSTextField(labelWithString: "")
    private var changeBtn: NSButton!, offBtn: NSButton!
    private var combo: Combo?
    private var monitor: Any?
    private var asked = Set<Int>()
    private var lastSeen: Int?

    override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 230), styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = "Sidesnip 权限和按键检查"
        window.isReleasedWhenClosed = false
        window.delegate = self

        accessBtn = NSButton(title: "去授权", target: self, action: #selector(askAccess))
        screenBtn = NSButton(title: "去授权", target: self, action: #selector(askScreen))
        useBtn = NSButton(title: "用这个键触发", target: self, action: #selector(useSeen))
        useBtn.isEnabled = false
        changeBtn = NSButton(title: "修改", target: self, action: #selector(change))
        offBtn = NSButton(title: "停用", target: self, action: #selector(off))
        let grid = NSGridView(views: [
            [label("辅助功能（只有侧键需要）"), access, accessBtn],
            [label("屏幕录制（读取屏幕）"), screen, screenBtn],
            [label("最近按下的鼠标键"), button, useBtn],
            [label("当前触发键"), trigger, NSGridCell.emptyContentView],
            [label("键盘快捷键"), keys, NSStackView(views: [changeBtn, offBtn])],
        ])
        grid.rowSpacing = 10
        grid.columnSpacing = 14
        grid.rowAlignment = .firstBaseline
        grid.column(at: 1).width = 190

        let buttons = NSStackView(views: [
            NSButton(title: "立即截图", target: self, action: #selector(capture)),
            NSButton(title: "重启 Sidesnip", target: self, action: #selector(restart)),
        ])
        let all = NSStackView(views: [grid, result, buttons])
        all.orientation = .vertical
        all.alignment = .leading
        all.spacing = 16
        all.translatesAutoresizingMaskIntoConstraints = false
        let root = window.contentView!
        root.addSubview(all)
        NSLayoutConstraint.activate([
            all.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            all.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            all.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            all.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20),
        ])
        window.center()
    }

    func show() {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func update(accessibility: Bool, listening: Bool, screen ok: Bool, trigger n: Int, combo c: Combo?) {
        set(access, accessibility ? (listening ? "已授权，正在监听" : "已授权，但监听未启动") : "未授权", good: accessibility && listening)
        set(screen, ok ? "已授权" : "未授权（授权后需重启）", good: ok)
        accessBtn.isHidden = accessibility
        screenBtn.isHidden = ok
        trigger.stringValue = Self.name(n)
        combo = c
        showKeys()
        useBtn.isEnabled = lastSeen.map { $0 > 2 && $0 != n } ?? false
    }

    func seen(_ n: Int) {
        lastSeen = n
        button.stringValue = Self.name(n)
    }

    func report(_ text: String, good: Bool) { set(result, text, good: good) }

    // MARK: keyboard shortcut

    private func showKeys() {
        let on = monitor != nil
        keys.stringValue = on ? "请按新的组合键…" : combo?.text ?? "未设置"
        keys.textColor = on ? .controlAccentColor : .labelColor
        changeBtn.title = on ? "取消" : combo == nil ? "设置" : "修改"
        offBtn.isHidden = on || combo == nil
    }

    /// Waits for the next key; the shortcut rests meanwhile.
    func record() {
        guard monitor == nil else { return }
        report("", good: true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in self?.pressed(e); return nil }
        onRecording(true)
        showKeys()
    }

    private func stop() {
        guard let m = monitor else { return }
        NSEvent.removeMonitor(m)
        monitor = nil
        onRecording(false)
        showKeys()
    }

    func pressed(_ e: NSEvent) {
        let c = Combo(e)
        if c.code == 53 && c.mods.isEmpty { stop(); return }          // Esc
        if let p = c.problem { report(p, good: false); return }       // keep waiting for a better one
        stop()
        choose(c)
    }

    private func choose(_ c: Combo?) {
        if onCombo(c) { report(c.map { "快捷键已改为 \($0.text)" } ?? "已停用键盘快捷键", good: true) }
        else { report("系统不接受 \(c?.text ?? "")，请换一个", good: false) }
    }

    func windowDidResignKey(_ n: Notification) { stop() }

    @objc private func change() { if monitor == nil { record() } else { stop() } }
    @objc private func off() { choose(nil) }

    static func name(_ n: Int) -> String {
        switch n {
        case 2: return "编号 2（中键）"
        case 3: return "编号 3（通常是后侧键）"
        case 4: return "编号 4（通常是前侧键）"
        default: return "编号 \(n)"
        }
    }

    private func label(_ s: String) -> NSTextField { NSTextField(labelWithString: s) }

    private func set(_ f: NSTextField, _ s: String, good: Bool) {
        f.stringValue = s
        f.textColor = good ? .systemGreen : .systemRed
    }

    /// First click: the system prompt. The system shows it only once, so later clicks open the settings page.
    private func ask(_ p: Permission, _ key: Int) {
        if asked.insert(key).inserted { p.request() } else { p.openSettings() }
    }

    @objc private func askAccess() { ask(.accessibility, 0) }
    @objc private func askScreen() { ask(.screen, 1) }
    @objc private func useSeen() { if let n = lastSeen { onUseButton(n) } }
    @objc private func capture() { onCapture() }
    @objc private func restart() { onRestart() }
}
