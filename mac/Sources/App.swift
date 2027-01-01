import AppKit

final class App: NSObject, NSApplicationDelegate {
    private let tap: SideButtonTap
    private let check = CheckWindow()
    private var status: NSStatusItem!
    private let menu = StatusMenu()
    private var timer: Timer?
    private var combo = Combo.load()
    private var hotKey: HotKey?
    private var capturing = false
    private var overlay: OverlayWindows?
    private var longShot: LongShot?

    override init() {
        let saved = UserDefaults.standard.integer(forKey: "button")
        tap = SideButtonTap(trigger: saved > 2 ? saved : 4)
        super.init()
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        // Only one at a time; two would both answer the button.
        let me = NSRunningApplication.current
        if let id = me.bundleIdentifier, NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0 != me && !$0.isTerminated }) {
            NSApp.terminate(nil)
            return
        }
        buildMenu()
        tap.onTrigger = { [weak self] in self?.trigger() }
        tap.onSeen = { [weak self] in self?.check.seen($0); self?.refresh() }
        check.onCapture = { [weak self] in self?.capture() }
        check.onRestart = { [weak self] in self?.restart() }
        check.onUseButton = { [weak self] in
            self?.setTrigger($0)
        }
        check.onCombo = { [weak self] in self?.setCombo($0) ?? false }
        check.onRecording = { [weak self] in self?.listen(!$0) }       // so that the present one can be pressed too
        listen(true)
        refresh()
        // Permissions can be given or taken away at any time, and the system may switch the tap off.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.overlay?.core.end(.cancel)             // a display came or went: the frozen picture no longer fits
            self?.longShot?.finish(.edit)
        }
        // Accessibility is only for the side button. Who uses the keyboard and never gave it is told once, not at every start.
        let d = UserDefaults.standard
        if Permission.accessibility.granted { d.set(true, forKey: "sideButtonUsed") }
        let missesButton = !Permission.accessibility.granted && (hotKey == nil || d.bool(forKey: "sideButtonUsed") || !d.bool(forKey: "welcomed"))
        if !Permission.screen.granted || missesButton { check.show() }
        d.set(true, forKey: "welcomed")
    }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        check.show()
        return false
    }

    func applicationWillTerminate(_ n: Notification) { tap.stop() }

    private func refresh() {
        let ok = Permission.accessibility.granted
        if !ok { tap.stop() }
        else if !tap.running { _ = tap.start() }
        else { tap.keepAlive() }
        check.update(accessibility: ok, listening: tap.running, screen: Permission.screen.granted, trigger: tap.trigger, combo: combo)
    }

    /// What the side button and the shortcut do depends on what is on screen.
    private func trigger() {
        if let longShot { longShot.finish(.copy) } else if let overlay { overlay.core.sideButton() } else { capture() }
    }

    private func capture() {
        if capturing || overlay != nil || longShot != nil { return }
        guard Permission.screen.granted else {
            check.report("还没有屏幕录制权限。请先授权，再点“重启 Sidesnip”。", good: false)
            check.show()
            return
        }
        freeze()
    }

    /// Freezes the screens and opens the overlay on them; with a long picture, to edit that.
    private func freeze(long: Shot? = nil, region: CGRect = .zero) {
        capturing = true
        Task { @MainActor in
            defer { capturing = false }
            do {
                let shots = try await ScreenGrabber.grabAll()       // first of all, so open menus and tooltips are kept
                open(shots.map { m in
                    var m = m
                    m.notch = NSScreen.screens.first { $0.displayID == m.id }?.safeAreaInsets.top ?? 0
                    return m
                }, long, region)
            } catch {
                if let long { copy(long) }                          // do not lose it
                fail("截图失败", error)
            }
        }
    }

    private func open(_ monitors: [Monitor], _ long: Shot?, _ region: CGRect) {
        let d = UserDefaults.standard
        let core = Overlay(monitors: monitors, windows: WindowFinder.snapshot(), pointer: CGEvent(source: nil)?.location ?? monitors[0].frame.origin,
                           size: d.integer(forKey: "size"), color: d.integer(forKey: "color"), long: long, longRegion: region)
        let w = OverlayWindows(core: core)
        core.onCopyColor = { hex in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(hex, forType: .string)
        }
        core.onEnd = { [weak self, weak core] outcome in
            guard let self, let core else { return true }
            return finished(outcome, core)
        }
        overlay = w
        w.show()
    }

    private func finished(_ o: Outcome, _ core: Overlay) -> Bool {
        UserDefaults.standard.set(core.size, forKey: "size")
        UserDefaults.standard.set(core.color, forKey: "color")
        let shot = o == .copy || o == .save ? core.result() : nil
        if o == .save {
            guard let shot else { return false }
            overlay?.setBehind(true)
            if !save(shot) { overlay?.setBehind(false); overlay?.takeKeyboard(); return false }
        }
        overlay?.close()
        overlay = nil
        if o == .copy { if let shot { copy(shot) } else { fail("截图失败", ScreenGrabber.Failure(errorDescription: "无法裁剪选区")) } }
        if o == .save { flash() }
        if o == .long { startLong(core) }
        return true
    }

    /// Asks for a file and gives the focus back to the program that had it.
    private func save(_ shot: Shot) -> Bool {
        let previous = NSWorkspace.shared.frontmostApplication
        let saved = Saver.ask(shot)
        if let previous, previous != .current { NSApp.yieldActivation(to: previous); previous.activate() }
        return saved
    }

    private func startLong(_ core: Overlay) {
        // A region across two displays: the display with most of it.
        func share(_ m: Monitor) -> CGFloat { let i = m.frame.intersection(core.sel); return i.isEmpty ? 0 : i.width * i.height }
        guard let m = core.monitors.max(by: { share($0) < share($1) }) else { return }
        let region = core.sel.intersection(m.frame), l = LongShot(region: region, on: m)
        l.onDone = { [weak self] shot, how in
            guard let self else { return }
            longShot = nil
            guard let shot else {
                if how != .cancel { fail("长截图失败", ScreenGrabber.Failure(errorDescription: "没有读到画面，请重试")) }
                return
            }
            switch how {
            case .cancel: break
            case .copy: copy(shot)
            case .save: if save(shot) { flash() } else { freeze(long: shot, region: region) }      // cancelled: go on editing
            case .edit: freeze(long: shot, region: region)
            }
        }
        longShot = l
        l.show()
    }

    private func copy(_ shot: Shot) {
        Task { @MainActor in
            let data = await Task.detached(priority: .userInitiated) { Clipboard.encode(shot) }.value
            if let data, Clipboard.write(data) { flash() } else { fail("复制失败", ScreenGrabber.Failure(errorDescription: "无法写入剪贴板，请再截一次")) }
        }
    }

    private func fail(_ what: String, _ error: Error) {
        Log.write("\(what)：\(error)")
        check.report("\(what)：\(error.localizedDescription)", good: false)
        check.show()
    }

    // MARK: menu bar

    private var state: StatusMenu.State { .init(enabled: tap.enabled, trigger: tap.trigger, combo: hotKey == nil ? nil : combo, autostart: Autostart.state) }

    private func buildMenu() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        menu.state = { [weak self] in self?.state ?? .init() }
        menu.onCapture = { [weak self] delay in DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self?.capture() } }
        menu.onEnable = { [weak self] on in self?.tap.enabled = on; self?.showState() }
        menu.onTrigger = { [weak self] in self?.setTrigger($0) }
        menu.onCombo = { [weak self] in self?.check.show(); self?.check.record() }
        menu.onAutostart = { [weak self] in self?.toggleAutostart() }
        menu.onCheck = { [weak self] in self?.check.show() }
        status.menu = menu.menu
        showState()
    }

    private func setTrigger(_ n: Int) {
        tap.trigger = n
        UserDefaults.standard.set(n, forKey: "button")
        refresh()
        showState()
    }

    private func listen(_ on: Bool) {
        hotKey?.release()
        hotKey = on ? combo.flatMap { HotKey($0) { [weak self] in self?.trigger() } } : nil
        showState()
    }

    /// False when the system refuses it; the old one stays.
    private func setCombo(_ c: Combo?) -> Bool {
        let old = combo
        combo = c
        listen(true)
        if c != nil && hotKey == nil { combo = old; listen(true); return false }
        Combo.save(c)
        refresh()
        return true
    }

    private func showState() {
        status.button?.image = Logo.menuBar
        status.button?.appearsDisabled = !tap.enabled && hotKey == nil
        status.button?.toolTip = StatusMenu.tip(state)
    }

    /// A short tick in the menu bar, so a finished capture is confirmed.
    private func flash() {
        status.button?.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "完成")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.showState() }
    }

    private func toggleAutostart() {
        do {
            switch Autostart.state {
            case .on: try Autostart.set(false)
            case .off: try Autostart.set(true)
            case .needsApproval: break                       // only the user can allow it again
            }
            if Autostart.state == .needsApproval { Autostart.openSettings() }
        } catch { fail("设置开机自动启动失败", error) }
    }

    /// Screen recording permission only takes effect in a new process.
    private func restart() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.1; done; open \"$1\"",
                       String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        do { try p.run(); NSApp.terminate(nil) } catch { Log.write("重启失败：\(error)") }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID }
}
