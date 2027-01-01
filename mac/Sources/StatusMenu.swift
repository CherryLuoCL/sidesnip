import AppKit

/// The menu bar menu. Asks for the state whenever it opens, as permissions and login items can be changed elsewhere.
final class StatusMenu: NSObject, NSMenuDelegate {
    /// `enabled`: the side button really works.
    struct State { var enabled = true, trigger = 4, combo: Combo? = .standard, autostart = Autostart.State.off }

    let menu = NSMenu()
    var state: () -> State = { State() }
    var onCapture: (_ delay: Double) -> Void = { _ in }
    var onEnable: (Bool) -> Void = { _ in }
    var onAutostart: () -> Void = {}
    var onSettings: () -> Void = {}

    private let shoot = NSMenuItem(), enable = NSMenuItem(), auto = NSMenuItem()

    override init() {
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
        func add(_ i: NSMenuItem, _ title: String, _ action: Selector?, to m: NSMenu) {
            i.title = title; i.action = action; i.target = self
            m.addItem(i)
        }
        add(shoot, "立即截图", #selector(now), to: menu)
        add(NSMenuItem(), "3 秒后截图", #selector(later), to: menu)
        menu.addItem(.separator())
        add(enable, "侧键截图", #selector(toggle), to: menu)
        add(auto, "开机自动启动", #selector(autostart), to: menu)
        menu.addItem(.separator())
        let more = NSMenuItem()
        add(more, "设置…", #selector(settings), to: menu)
        more.keyEquivalent = ","
        let quit = NSMenuItem(title: "退出 Sidesnip", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        menuNeedsUpdate(menu)
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        let s = state()
        enable.state = s.enabled ? .on : .off
        shoot.keyEquivalent = s.combo?.menuKey ?? ""
        shoot.keyEquivalentModifierMask = s.combo?.mods ?? []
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
    @objc private func autostart() { onAutostart() }
    @objc private func settings() { onSettings() }
}
