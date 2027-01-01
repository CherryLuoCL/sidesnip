import AppKit

/// The menu bar menu. Asks for the state whenever it opens, as permissions and login items can be changed elsewhere.
final class StatusMenu: NSObject, NSMenuDelegate {
    struct State { var enabled = true, trigger = 4, combo: Combo? = .standard, autostart = Autostart.State.off }

    let menu = NSMenu()
    var state: () -> State = { State() }
    var onCapture: (_ delay: Double) -> Void = { _ in }
    var onEnable: (Bool) -> Void = { _ in }
    var onTrigger: (Int) -> Void = { _ in }
    var onCombo: () -> Void = {}
    var onAutostart: () -> Void = {}
    var onCheck: () -> Void = {}

    private let enable = NSMenuItem(), auto = NSMenuItem(), which = NSMenuItem()
    private let front = NSMenuItem(), back = NSMenuItem(), other = NSMenuItem(), keys = NSMenuItem()

    override init() {
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
        func add(_ i: NSMenuItem, _ title: String, _ action: Selector?, to m: NSMenu) {
            i.title = title; i.action = action; i.target = self
            m.addItem(i)
        }
        add(NSMenuItem(), "立即截图", #selector(now), to: menu)
        add(NSMenuItem(), "3 秒后截图", #selector(later), to: menu)
        menu.addItem(.separator())
        add(enable, "启用侧键截图", #selector(toggle), to: menu)
        add(which, "触发按键", nil, to: menu)
        let sub = NSMenu()
        sub.autoenablesItems = false
        add(front, "前侧键（前进）", #selector(pick), to: sub)
        add(back, "后侧键（后退）", #selector(pick), to: sub)
        add(other, "", #selector(pick), to: sub)
        front.tag = 4; back.tag = 3
        which.submenu = sub
        add(keys, "", #selector(combo), to: menu)
        menu.addItem(.separator())
        add(auto, "开机自动启动", #selector(autostart), to: menu)
        add(NSMenuItem(), "权限和按键检查…", #selector(check), to: menu)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 Sidesnip", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        menuNeedsUpdate(menu)
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        let s = state()
        enable.state = s.enabled ? .on : .off
        front.state = s.trigger == 4 ? .on : .off
        back.state = s.trigger == 3 ? .on : .off
        // A mouse can report other numbers; they are chosen in the check window.
        other.isHidden = s.trigger == 3 || s.trigger == 4
        other.tag = s.trigger
        other.title = "编号 \(s.trigger)"
        other.state = .on
        keys.title = "截图快捷键：\(s.combo?.text ?? "未设置")…"
        auto.state = s.autostart == .on ? .on : s.autostart == .needsApproval ? .mixed : .off
        auto.title = s.autostart == .needsApproval ? "开机自动启动（需在系统设置中允许）" : "开机自动启动"
    }

    static func tip(_ s: State) -> String {
        let key = s.trigger == 4 ? "前侧键" : s.trigger == 3 ? "后侧键" : "编号 \(s.trigger) 的按键"
        let ways = (s.enabled ? [key] : []) + (s.combo.map { [$0.text + " "] } ?? [])
        return "Sidesnip 截图 - " + (ways.isEmpty ? "已暂停" : ways.joined(separator: "或 ") + "触发")
    }

    @objc private func now() { onCapture(0.25) }              // once the menu has disappeared
    @objc private func later() { onCapture(3) }
    @objc private func toggle() { onEnable(!state().enabled) }
    @objc private func pick(_ i: NSMenuItem) { onTrigger(i.tag) }
    @objc private func combo() { onCombo() }
    @objc private func autostart() { onAutostart() }
    @objc private func check() { onCheck() }
}
