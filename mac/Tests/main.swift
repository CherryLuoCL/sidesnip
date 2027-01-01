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

extension CheckWindow {
    /// A picture of the window for looking at, when SIDESNIP_SHOTS is set.
    func save(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SIDESNIP_SHOTS"], let v = window.contentView else { return }
        window.appearance = NSAppearance(named: .aqua)
        window.layoutIfNeeded()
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
        tap.trigger = 4; tap.enabled = false
        check("停用后全部放行", !tap.handle(.otherMouseDown, ev(.otherMouseDown, 4)) && !tap.handle(.otherMouseUp, ev(.otherMouseUp, 4)))
        tap.enabled = true
        pump()
    }

    print("菜单")
    do {
        let m = StatusMenu()
        var s = StatusMenu.State(), log: [String] = []
        m.state = { s }
        m.onCapture = { log.append("截图 \($0)") }
        m.onEnable = { s.enabled = $0; log.append("启用 \($0)") }
        m.onTrigger = { s.trigger = $0; log.append("按键 \($0)") }
        m.onCombo = { log.append("快捷键") }
        m.onAutostart = { log.append("自启") }
        m.onCheck = { log.append("检查") }
        func item(_ t: String, in menu: NSMenu? = nil) -> NSMenuItem? { m.menuNeedsUpdate(m.menu); return (menu ?? m.menu).items.first { $0.title == t } }
        func click(_ i: NSMenuItem?) { if let i, let a = i.action { NSApp.sendAction(a, to: i.target, from: i) } }
        let titles = m.menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        check("项目齐全", titles == ["立即截图", "3 秒后截图", "启用侧键截图", "触发按键", "截图快捷键：⌃⇧A…", "开机自动启动", "权限和按键检查…", "退出 Sidesnip"])
        let sub = item("触发按键")!.submenu!
        click(item("立即截图")); click(item("3 秒后截图")); click(item("启用侧键截图")); click(item("后侧键（后退）", in: sub)); click(item("截图快捷键：⌃⇧A…")); click(item("开机自动启动")); click(item("权限和按键检查…"))
        check("每一项都有作用", log == ["截图 0.25", "截图 3.0", "启用 false", "按键 3", "快捷键", "自启", "检查"])
        check("勾选跟着状态走", item("启用侧键截图")?.state == .off && item("后侧键（后退）", in: sub)?.state == .on && item("前侧键（前进）", in: sub)?.state == .off)
        check("侧键关掉后提示里只剩快捷键", StatusMenu.tip(s) == "Sidesnip 截图 - ⌃⇧A 触发")
        s.combo = nil
        check("都关掉时提示已暂停", StatusMenu.tip(s).hasSuffix("已暂停") && item("截图快捷键：未设置…") != nil)
        s = .init(enabled: true, trigger: 5, autostart: .needsApproval)
        check("其他编号的按键也能显示", item("编号 5", in: sub)?.isHidden == false && item("开机自动启动（需在系统设置中允许）")?.state == .mixed)
        s = .init(); m.menuNeedsUpdate(m.menu)
        check("默认是前侧键", item("前侧键（前进）", in: sub)?.state == .on && sub.items.filter { !$0.isHidden }.count == 2 && StatusMenu.tip(s) == "Sidesnip 截图 - 前侧键或 ⌃⇧A 触发")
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

        let w = CheckWindow()
        var state: [String] = [], accept = true
        w.onRecording = { state.append($0 ? "暂停旧的" : "恢复") }
        w.onCombo = { state.append($0?.text ?? "无"); return accept }
        func key(_ k: Int, _ m: NSEvent.ModifierFlags) {
            w.pressed(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(k))!)
        }
        w.record(); key(kVK_Escape, [])
        check("改键时 Esc 放弃", state == ["暂停旧的", "恢复"])
        state = []; w.record(); key(kVK_ANSI_A, []); key(kVK_ANSI_S, [.control, .option])
        check("不合适的键继续等，合适的采用", state == ["暂停旧的", "恢复", "⌃⌥S"])
        state = []; w.record(); w.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        check("点到别处就结束改键", state == ["暂停旧的", "恢复"])
        accept = false; w.record(); key(kVK_ANSI_S, [.control, .option])
        w.update(accessibility: true, listening: true, screen: true, trigger: 4, combo: .standard)
        w.save("快捷键被拒绝"); w.record(); w.save("正在改键")
        w.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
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
if runs("long") { longTests() }
print(failed == 0 ? "全部通过" : "\(failed) 项失败")
exit(failed == 0 ? 0 : 1)
