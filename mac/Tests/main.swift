import AppKit
import Carbon.HIToolbox
import ImageIO

setvbuf(stdout, nil, _IOLBF, 0)           // so nothing is lost if a test crashes
var failed = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "  通过" : "  失败", name); if !ok { failed += 1 } }

func bytes(_ i: CGImage) -> [UInt8] {
    var d = [UInt8](repeating: 0, count: i.width * i.height * 4)
    d.withUnsafeMutableBytes {
        CGContext(data: $0.baseAddress, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: i.colorSpace!,
                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            .draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
    }
    for k in stride(from: 3, to: d.count, by: 4) { d[k] = 255 }
    return d
}

extension SettingsWindow {
    /// A picture of the window for looking at, when SIDESNIP_SHOTS is set.
    func save(_ name: String, dark: Bool = false) {
        guard let dir = ProcessInfo.processInfo.environment["SIDESNIP_SHOTS"], let v = window.contentView else { return }
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.layoutIfNeeded(); window.displayIfNeeded()
        let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: r)
        try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }
}

func pump(_ s: Double = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

let part = CommandLine.arguments.dropFirst().first ?? "all"        // the parts are independent and run at the same time
func runs(_ p: String) -> Bool { part == "all" || part == p }

func basicTests() {
    _ = NSApplication.shared
    print("侧键")
    do {
        func ev(_ t: CGEventType, _ n: Int64) -> CGEvent {
            let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: .zero, mouseButton: .center)!
            e.setIntegerValueField(.mouseEventButtonNumber, value: n)
            return e
        }
        let tap = SideButtonTap(trigger: 4)
        var fired = 0, seen: [Int] = []
        tap.onTrigger = { fired += 1 }
        tap.onSeen = { seen.append($0) }
        check("触发键按下被拦截", tap.handle(.otherMouseDown, ev(.otherMouseDown, 4)))
        check("回调里不直接截图", fired == 0)
        check("触发键松开被拦截", tap.handle(.otherMouseUp, ev(.otherMouseUp, 4)))
        check("没有按下时的松开不拦截", !tap.handle(.otherMouseUp, ev(.otherMouseUp, 4)))
        check("其他键放行", !tap.handle(.otherMouseDown, ev(.otherMouseDown, 3)) && !tap.handle(.otherMouseUp, ev(.otherMouseUp, 3)))
        pump()
        check("只触发一次，编号都有记录", fired == 1 && seen == [4, 3])
        _ = tap.handle(.otherMouseDown, ev(.otherMouseDown, 4))
        tap.trigger = 3
        check("按住时换触发键，松开仍被拦截", tap.handle(.otherMouseUp, ev(.otherMouseUp, 4)))
        pump()
        let name = "Sidesnip.Tests.side.\(getpid())", d = UserDefaults(suiteName: name)!       // never the real settings
        check("新用户的侧键默认关", !SideButtonTap.wanted(granted: false, d))
        check("授权过的老用户默认开", SideButtonTap.wanted(granted: true, d))
        d.set(true, forKey: "sideButtonUsed"); check("以前用过侧键的也默认开", SideButtonTap.wanted(granted: false, d))
        d.set(false, forKey: "sideButton"); check("关掉以后，重启也还是关", !SideButtonTap.wanted(granted: true, d))
        d.set(true, forKey: "sideButton"); check("打开也记得住", SideButtonTap.wanted(granted: false, d))
        d.removePersistentDomain(forName: name)
    }

    print("菜单")
    do {
        let m = StatusMenu()
        var s = StatusMenu.State(), log: [String] = []
        m.state = { s }
        m.onCapture = { log.append("截图 \($0)") }
        m.onEnable = { s.enabled = $0; log.append("启用 \($0)") }
        m.onAutostart = { log.append("自启") }
        m.onSettings = { log.append("设置") }
        func item(_ t: String) -> NSMenuItem? { m.menuNeedsUpdate(m.menu); return m.menu.items.first { $0.title == t } }
        func click(_ i: NSMenuItem?) { if let i, let a = i.action { NSApp.sendAction(a, to: i.target, from: i) } }
        let titles = m.menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        check("项目齐全", titles == ["立即截图", "3 秒后截图", "侧键截图", "开机自动启动", "设置…", "退出 Sidesnip"])
        for t in titles.dropLast() { click(item(t)) }
        check("每一项都有作用", log == ["截图 0.25", "截图 3.0", "启用 false", "自启", "设置"])
        check("勾选跟着状态走", item("侧键截图")?.state == .off)
        check("立即截图旁边显示快捷键", item("立即截图")?.keyEquivalent == "a" && item("立即截图")?.keyEquivalentModifierMask == [.control, .shift])
        check("侧键关掉后提示里只剩快捷键", StatusMenu.tip(s) == "Sidesnip 截图 - ⌃⇧A 触发")
        s.combo = nil
        check("都关掉时提示已暂停", StatusMenu.tip(s).hasSuffix("已暂停") && item("立即截图")?.keyEquivalent == "")
        s = .init(enabled: true, trigger: 5, autostart: .needsApproval)
        check("等系统允许的自启有说明", item("开机自动启动（需在系统设置中允许）")?.state == .mixed)
        s = .init(); m.menuNeedsUpdate(m.menu)
        check("两种方式都提到", item("侧键截图")?.state == .on && StatusMenu.tip(s) == "Sidesnip 截图 - 前侧键或 ⌃⇧A 触发")
        s.combo = nil
        check("没有快捷键时只提侧键", StatusMenu.tip(s) == "Sidesnip 截图 - 前侧键触发")
    }

    print("键盘快捷键")
    do {
        func c(_ k: Int, _ m: NSEvent.ModifierFlags) -> Combo { Combo(code: k, mods: m) }
        check("显示", c(kVK_ANSI_A, [.control, .shift]).text == "⌃⇧A" && c(kVK_ANSI_1, [.option, .command]).text == "⌥⌘1" && c(kVK_F5, []).text == "F5" && c(kVK_Space, .option).text == "⌥空格")
        check("默认的可以用", Combo.standard.problem == nil)
        check("会影响打字的不收", c(kVK_ANSI_A, []).problem != nil && c(kVK_ANSI_A, .shift).problem != nil && c(kVK_Return, []).problem != nil)
        check("⌘C 这样的不收，⌥⌘C 可以", c(kVK_ANSI_C, .command).problem != nil && c(kVK_ANSI_C, [.option, .command]).problem == nil)
        check("单独的 F 键可以", c(kVK_F19, []).problem == nil)
        check("多余的修饰不算在内", c(kVK_F5, [.function, .capsLock, .control]) == c(kVK_F5, .control))
        let name = "Sidesnip.Tests.\(getpid())", d = UserDefaults(suiteName: name)!       // never the real settings
        check("没存过时用默认的", Combo.load(d) == .standard)
        Combo.save(c(kVK_F5, [.command, .shift]), d); let kept = Combo.load(d)
        Combo.save(nil, d); let none = Combo.load(d)
        check("能存下来，停用也记得住", kept == c(kVK_F5, [.command, .shift]) && none == nil)
        d.removePersistentDomain(forName: name)

        // Two at once, as during a long screenshot: each answers only its own.
        var log: [String] = []
        let odd: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        var a = HotKey(c(kVK_F19, odd)) { log.append("a") }, b = HotKey(c(kVK_F18, odd)) { log.append("b") }
        func press(_ id: UInt32?) {
            var e: EventRef?, i = EventHotKeyID(signature: HotKey.signature, id: id ?? 0)
            CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &e)
            SetEventParameter(e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &i)
            SendEventToEventTarget(e, GetApplicationEventTarget()); ReleaseEvent(e)
            pump()
        }
        check("两个都注册上了", a != nil && b != nil)
        let ia = a?.id, ib = b?.id
        press(ia); press(ib); press(ia)
        check("各认各的键", log == ["a", "b", "a"])
        b?.release(); b = nil; press(ib); press(ia)
        check("放掉一个，另一个照常", log == ["a", "b", "a", "a"])
        a?.release(); a = nil; press(ia)
        check("放掉后不再响应", log.count == 4)

        check("拆成一个个键帽", Combo.standard.caps == ["⌃", "⇧", "A"] && c(kVK_Space, .option).caps == ["⌥", "空格"] && c(kVK_F12, [.command]).caps == ["⌘", "F12"])
    }

    print("设置窗口")
    do {
        let w = SettingsWindow()
        var log: [String] = [], accept = true
        w.keys.onRecording = { log.append($0 ? "暂停旧的" : "恢复") }
        w.keys.onCombo = { log.append($0?.text ?? "无"); return accept }
        w.onSide = { log.append("侧键 \($0)") }; w.onUseButton = { log.append("按键 \($0)") }; w.onAutostart = { log.append("自启") }
        w.onCapture = { log.append("截图") }; w.onRestart = { log.append("重启") }
        w.onAsk = { log.append("\($0 == .screen ? "屏幕录制" : "辅助功能")\($1 ? "，打开设置" : "，系统询问")") }
        func did(_ what: [String]) -> Bool { defer { log = [] }; if log != what { print("        实际：\(log)") }; return log == what }
        func shows(_ r: NSView) -> Bool { !r.isHiddenOrHasHiddenAncestor }
        var s = SettingsWindow.State(screen: false)
        w.update(s)
        check("第一次打开只要屏幕录制，不提辅助功能", shows(w.screenRow) && !shows(w.accessRow) && !shows(w.whichRow) && w.side.state == .off && did([]))
        check("先说清楚为什么要", w.screenRow.note.stringValue.contains("画面只留在这台电脑，不联网"))
        w.save("设置-第一次")
        w.press("以后再说"); check("可以以后再说", !shows(w.screenRow) && did([]))
        w.open(); check("再打开时又能授权", shows(w.screenRow)); w.window.orderOut(nil)
        w.press("允许…"); check("点了允许才由系统询问", did(["屏幕录制，系统询问"]))
        w.save("设置-等重启")
        w.press("打开系统设置"); w.press("重启 Sidesnip"); check("之后可以打开系统设置或重启", did(["屏幕录制，打开设置", "重启"]))
        s.screen = true; w.update(s); check("授权后这一项消失", !shows(w.screenRow))
        w.report("", good: true); w.save("设置-平时")

        w.side.performClick(nil); check("打开侧键", did(["侧键 true"]))
        s.side = true; w.update(s)
        check("这时才说明并请求辅助功能", shows(w.accessRow) && shows(w.whichRow) && w.accessRow.note.stringValue.contains("不记录键盘输入"))
        w.save("设置-侧键要授权")
        w.press("允许…"); w.press("允许…"); w.press("以后再说"); check("一次只问一项，以后再说就关掉侧键", did(["辅助功能，系统询问", "辅助功能，打开设置", "侧键 false"]))
        s.access = true; w.update(s); check("授权后说明消失，可以选前后键", !shows(w.accessRow) && shows(w.whichRow) && w.which.selectedSegment == 0)
        w.which.selectedSegment = 1; w.which.sendAction(w.which.action, to: w.which.target); check("换成后侧键", did(["按键 3"]))
        s.trigger = 3; w.update(s); w.seen(4); check("普通的前后键不用另外提示", w.which.selectedSegment == 1 && w.whichRow.note.stringValue == "前侧键靠近鼠标头部")
        w.seen(6); w.save("设置-编号特别的键"); w.press("改用它"); check("编号特别的键也能用", did(["按键 6"]))
        s.trigger = 6; w.update(s); check("并且显示出来", w.which.segmentCount == 3 && w.which.label(forSegment: 2) == "编号 6" && w.which.selectedSegment == 2)
        w.auto.performClick(nil); w.press("立即截图"); check("自启和立即截图", did(["自启", "截图"]))
        s.autostart = .needsApproval; w.update(s); check("自启要系统允许时说明", w.autoRow.note.stringValue.contains("系统设置")); s.autostart = .on; s.trigger = 4; w.update(s)
        w.save("设置-全开"); w.save("设置-全开-深色", dark: true)
        check("窗口正好装下内容", w.window.contentView!.subviews[0].frame.height == w.window.contentView!.frame.height)

        func key(_ k: Int, _ m: NSEvent.ModifierFlags) {
            w.keys.pressed(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(k))!)
        }
        w.keys.record(); w.save("设置-正在改键"); key(kVK_Escape, [])
        check("改键时 Esc 放弃", did(["暂停旧的", "恢复"]))
        w.keys.record(); key(kVK_ANSI_A, []); let why = w.comboRow.note.stringValue; key(kVK_ANSI_S, [.control, .option])
        check("不合适的键说明原因并继续等，合适的采用", why.contains("影响打字") && did(["暂停旧的", "恢复", "⌃⌥S"]) && w.keys.combo?.text == "⌃⌥S" && w.comboRow.note.stringValue.hasPrefix("点一下"))
        w.keys.record(); w.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        check("点到别处就结束改键", did(["暂停旧的", "恢复"]))
        accept = false; w.keys.record(); key(kVK_ANSI_D, [.control, .option])
        check("系统不接受时保留原来的", did(["暂停旧的", "恢复", "⌃⌥D"]) && w.keys.combo?.text == "⌃⌥S" && w.comboRow.note.stringValue.contains("不接受"))
        w.save("设置-键被拒绝")
        w.report("截图失败：测试", good: false); check("出错时说明", shows(w.message) && w.message.stringValue == "截图失败：测试"); w.save("设置-出错")
    }

    print("监听位置")
    if AXIsProcessTrusted() {
        func mine() -> [CGEventTapInformation] {
            var n: UInt32 = 0
            CGGetEventTapList(0, nil, &n)
            var l = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(n))
            CGGetEventTapList(n, &l, &n)
            return l.prefix(Int(n)).filter { $0.tappingProcess == getpid() }
        }
        let tap = SideButtonTap(trigger: 99)          // a button no mouse has, so nothing real is swallowed
        check("启动", tap.start())
        let a = mine()
        check("在硬件层，且已启用", a.count == 1 && a[0].tapPoint == .cghidEventTap && a[0].enabled)
        tap.keepAlive(renewAfter: .zero)
        let b = mine()
        check("重装后仍只有一个", b.count == 1 && b[0].enabled && b[0].eventTapID != a[0].eventTapID)
        tap.stop()
        check("停止后不残留", mine().isEmpty)
    } else {
        print("  跳过：运行测试的程序没有辅助功能权限")
    }

    print("剪贴板")
    do {
        let w = 301, h = 199
        let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.displayP3)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let p = g.data!.assumingMemoryBound(to: UInt8.self)
        var rng = SystemRandomNumberGenerator()
        for i in 0..<(w * h * 4) { p[i] = i % 4 == 3 ? 255 : UInt8.random(in: 0...255, using: &rng) }
        let src = g.makeImage()!
        let board = NSPasteboard(name: .init("Sidesnip.Tests"))        // never the user's own clipboard
        check("写入", Clipboard.encode(Shot(image: src, scale: 2)).map { Clipboard.write($0, to: board) } ?? false)
        for t in [NSPasteboard.PasteboardType.png, .tiff] {
            let s = board.data(forType: t).flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
            let i = s.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
            let info = s.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]
            check("\(t.rawValue) 逐像素相同", i.map { bytes($0) == bytes(src) } ?? false)
            check("\(t.rawValue) 不带透明通道", !(info[kCGImagePropertyHasAlpha] as? Bool ?? false))
            check("\(t.rawValue) 标为 144 DPI", (info[kCGImagePropertyDPIWidth] as? Double).map { abs($0 - 144) < 0.1 } ?? false)
        }
        board.releaseGlobally()
    }
}

func grabTests() {
    print("读屏")
    if CGPreflightScreenCaptureAccess() {
        var done = false
        Task { @MainActor in
            defer { done = true }
            do {
                for m in try await ScreenGrabber.grabAll() {
                    let mode = CGDisplayCopyDisplayMode(m.id)!
                    check("\(m.image.width) × \(m.image.height) 是全分辨率", m.image.width == mode.pixelWidth && m.image.height == mode.pixelHeight)
                }
            } catch { check("读屏：\(error)", false) }
        }
        while !done { pump() }
    } else {
        print("  跳过：运行测试的程序没有屏幕录制权限")
    }
}

if runs("ui") { basicTests(); overlayTests(); grabTests() }
if runs("marks") { markTests() }
stitchTests()
windowTests()
if runs("long") { longTests() }
print(failed == 0 ? "全部通过" : "\(failed) 项失败")
exit(failed == 0 ? 0 : 1)
