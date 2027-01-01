import AppKit

// Real windows for about a second, with a synthetic picture: no permission needed, nothing of the user's screen is read.
_ = NSApplication.shared
NSApp.setActivationPolicy(.accessory)
var failed = 0
func check(_ n: String, _ ok: Bool) { print(ok ? "  通过" : "  失败", n); if !ok { failed += 1 } }
func pump(_ s: Double) {
    let end = Date().addingTimeInterval(s)
    while Date() < end { if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.01), inMode: .default, dequeue: true) { NSApp.sendEvent(e) } }
}
let top = CGDisplayBounds(CGMainDisplayID()).height
let monitors = NSScreen.screens.map { s -> Monitor in
    let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! CGDirectDisplayID, f = CGDisplayBounds(id), k = s.backingScaleFactor
    let g = CGContext(data: nil, width: Int(f.width * k), height: Int(f.height * k), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    g.setFillColor(Theme.rgb(60, 110, 160)); g.fill(CGRect(x: 0, y: 0, width: g.width, height: g.height))
    return Monitor(id: id, frame: f, scale: k, image: g.makeImage()!)
}
let before = NSWorkspace.shared.frontmostApplication
let at = CGEvent(source: nil)?.location ?? .zero
let core = Overlay(monitors: monitors, windows: [], pointer: at)
var got: Outcome?
let w = OverlayWindows(core: core)
core.onEnd = { got = $0; w.close(); return true }
let t = ContinuousClock.now
w.show()
print("  打开窗口 \(ContinuousClock.now - t)")
pump(0.25)
let panels = NSApp.windows.filter { $0.isVisible && $0.contentView is OverlayView }
check("每块屏幕一个窗口，大小盖满", panels.count == NSScreen.screens.count && zip(panels, NSScreen.screens).allSatisfy { $0.frame == $1.frame })
check("能收到键盘", NSApp.keyWindow?.contentView is OverlayView && NSApp.keyWindow?.firstResponder is OverlayView)
check("不抢走原来的前台程序", NSWorkspace.shared.frontmostApplication == before)
check("盖在菜单栏和程序坞之上", panels.allSatisfy { $0.level.rawValue > 101 } )
check("光标是十字", NSCursor.current == .crosshair)
if let p = NSApp.keyWindow {
    func key(_ code: UInt16, _ s: String, _ m: NSEvent.ModifierFlags = []) {
        NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: p.windowNumber,
                                         context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!, atStart: false)
    }
    key(0, "a", .command); pump(0.2)
    check("⌘A 送达", core.mode == .ready && core.sel == core.monitor(at: core.cur).frame)
    // A text box, driven through the real key handling.
    let m = core.monitor(at: core.cur).frame, spot = CGPoint(x: m.midX, y: m.midY)
    func click(_ q: CGPoint) { core.mouseMoved(q); core.mouseDown(q); core.mouseUp(q); core.onChange() }
    click(core.center(of: "text")!); click(core.center(of: "size", 1)!); click(spot)
    pump(0.05)
    let v = p.firstResponder as? NSTextView
    check("文字框得到焦点", v != nil && core.typing != nil)
    check("打字时让出输入法候选框的位置", p.level.rawValue > NSWindow.Level.statusBar.rawValue && p.level.rawValue < NSWindow.Level.popUpMenu.rawValue)
    if let v {
        v.insertText("重点看这里 OK", replacementRange: NSRange(location: NSNotFound, length: 0))
        key(36, "\r"); pump(0.05)
        check("Enter 换行，不结束截图", v.string == "重点看这里 OK\n" && got == nil)
        v.insertText("第二行", replacementRange: NSRange(location: NSNotFound, length: 0))
        v.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        core.onChange()
        check("组字过程中刷新不打断输入法", v.hasMarkedText())
        v.insertText("你", replacementRange: NSRange(location: NSNotFound, length: 0))
        key(0, "a", .command); pump(0.05)
        check("⌘A 在文字框里是全选文字", v.selectedRange().length == (v.string as NSString).length && core.typing != nil)
        let used = v.layoutManager!.usedRect(for: v.textContainer!), lines = (0..<2).map { v.layoutManager!.lineFragmentUsedRect(forGlyphAt: $0 * 11, effectiveRange: nil) }
        let at = p.contentView!.convert(v.bounds, from: v)
        check("文字框就在点击处", abs(at.minX + m.minX - core.typing!.x) < 0.01 && abs(m.maxY - at.maxY - core.typing!.y) < 0.01)
        key(36, "\r", .command); pump(0.05)
        check("⌘Enter 确定", core.typing == nil && core.marks.last?.text == "重点看这里 OK\n第二行你")
        if let mark = core.marks.last {
            let (st, lm, _) = Mark.layout(mark.text, size: mark.size, color: mark.color)
            let same = withExtendedLifetime(st) { (0..<2).allSatisfy { lm.lineFragmentUsedRect(forGlyphAt: $0 * 11, effectiveRange: nil) == lines[$0] } }
            check("确定后文字不跳动", same && abs(mark.grip.width - ceil(used.width)) < 0.01 && mark.grip.height == ceil(used.height))
        }
        check("确定后恢复层级和键盘", p.level == .screenSaver && p.firstResponder is OverlayView)
        click(CGPoint(x: spot.x, y: spot.y + 120)); pump(0.03)
        (p.firstResponder as? NSTextView)?.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        key(53, "\u{1b}"); pump(0.05)
        check("Esc 只放弃文字，不退出截图", core.typing == nil && core.marks.count == 1 && got == nil)
        key(6, "z", .command); pump(0.05); check("⌘Z 撤销文字", core.marks.isEmpty)
        key(6, "z", [.command, .shift]); pump(0.05); check("⌘⇧Z 重做", core.marks.count == 1)
    }
    key(53, "\u{1b}"); pump(0.15)
    check("Esc 退出，窗口都关掉", got == .cancel && !NSApp.windows.contains { $0.isVisible && $0.contentView is OverlayView })
}
w.close()
if AXIsProcessTrusted() {
    // A real key press through the system, with a combination nothing uses.
    var n = 0
    let odd = Combo(code: 80, mods: [.control, .option, .shift, .command]), k = HotKey(odd) { n += 1 }       // F19
    func press() {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: 80, keyDown: down)!
            e.flags = [.maskControl, .maskAlternate, .maskShift, .maskCommand, .maskSecondaryFn]       // as a real F key has
            e.post(tap: .cghidEventTap)
        }
        pump(0.2)
    }
    press()
    check("别的软件在前台时，快捷键也能收到", n == 1 && NSWorkspace.shared.frontmostApplication == before)
    k?.release(); press()
    check("放掉后不再收到", n == 1)
} else { print("  跳过：没有辅助功能权限，不能模拟按键") }
exit(failed == 0 ? 0 : 1)
