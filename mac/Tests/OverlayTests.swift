import AppKit
import UniformTypeIdentifiers

/// Drives the real overlay with synthetic pictures and synthetic clicks. Pictures go to the folder in SIDESNIP_SHOTS, if set.
private let shots = ProcessInfo.processInfo.environment["SIDESNIP_SHOTS"]

func desk(_ w: CGFloat, _ h: CGFloat, _ s: CGFloat) -> CGImage {
    let g = CGContext(data: nil, width: Int(w * s), height: Int(h * s), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    g.translateBy(x: 0, y: h * s); g.scaleBy(x: s, y: -s)
    g.setFillColor(Theme.rgb(60, 110, 160)); g.fill(CGRect(x: 0, y: 0, width: w, height: h))
    g.setFillColor(Theme.white); g.fill(CGRect(x: 200, y: 120, width: 900, height: 560))
    g.setFillColor(Theme.rgb(220, 220, 220)); g.fill(CGRect(x: 200, y: 120, width: 900, height: 36))
    NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: true)
    for i in 0..<18 {
        ("第 \(i + 1) 行：示例窗口里的文字 sample text \(i * 137)" as NSString)
            .draw(at: CGPoint(x: 230, y: 170 + i * 27), withAttributes: [.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.black])
    }
    NSGraphicsContext.current = nil
    return g.makeImage()!
}

final class Case {
    let o: Overlay
    var got: Outcome?, saves = false
    init(_ monitors: [Monitor], windows: [CGRect] = [CGRect(x: 200, y: 120, width: 900, height: 560)], long: Shot? = nil, region: CGRect = .zero) {
        o = Overlay(monitors: monitors, windows: windows, pointer: CGPoint(x: 700, y: 400), long: long, longRegion: region)
        o.onEnd = { [unowned self] in got = $0; return $0 == .save ? saves : true }
    }
    convenience init(_ w: CGFloat = 1400, _ h: CGFloat = 800, scale: CGFloat = 2, notch: CGFloat = 0) {
        self.init([Monitor(id: 1, frame: CGRect(x: 0, y: 0, width: w, height: h), scale: scale, image: desk(w, h, scale), notch: notch)])
    }
    func drag(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, shift: Bool = false) {
        o.mouseMoved(CGPoint(x: x0, y: y0)); o.mouseDown(CGPoint(x: x0, y: y0))
        for i in 1...12 { let t = CGFloat(i) / 12; o.mouseMoved(CGPoint(x: x0 + (x1 - x0) * t, y: y0 + (y1 - y0) * t), shift: shift) }
        o.mouseUp(CGPoint(x: x1, y: y1))
    }
    func click(_ p: CGPoint, clicks: Int = 1) { o.mouseMoved(p); o.mouseDown(p, clicks: clicks); o.mouseUp(p) }
    func click(_ id: String, _ arg: Int = 0) { click(o.center(of: id, arg)!) }
    func save(_ name: String, _ i: Int = 0) {
        guard let shots, let image = OverlayView(core: o, monitor: o.monitors[i]).snapshot() else { return }
        try! Clipboard.encode(image, as: .png, scale: o.monitors[i].scale)!.write(to: URL(fileURLWithPath: shots).appendingPathComponent(name))
    }
}

func overlayTests() {
    func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    let ids = ["rect", "ellipse", "arrow", "pen", "mosaic", "text", "long", "undo", "save", "cancel", "ok"]

    print("窗口识别")
    do {
        let me: pid_t = 7
        func w(_ layer: Int, _ b: CGRect, pid: pid_t = 1, alpha: Double = 1) -> [String: Any] {
            [kCGWindowLayer as String: layer, kCGWindowBounds as String: b.dictionaryRepresentation, kCGWindowOwnerPID as String: pid, kCGWindowAlpha as String: alpha]
        }
        let screen = r(0, 0, 1470, 956)
        let got = WindowFinder.pick([w(25, r(857, 0, 38, 33)), w(24, r(0, 0, 1470, 33)), w(101, screen), w(20, screen), w(5, r(1438, 50, 35, 862)),
                                     w(0, r(1, 1, 500, 500), pid: me), w(0, r(5, 5, 500, 500), alpha: 0), w(0, r(0, 33, 1470, 838)), w(0, screen)], displays: [screen], me: me)
        check("跳过程序坞的透明层、自己的窗口和看不见的窗口", got == [r(857, 0, 38, 33), r(0, 0, 1470, 33), r(0, 33, 1470, 838), screen])

        let c = Case()
        c.o.mouseMoved(p(600, 400))
        check("鼠标下的窗口被高亮", c.o.hover == r(200, 120, 900, 560))
        c.save("1-pick.png")
        c.click(p(600, 400))
        check("单击选中窗口", c.o.mode == .ready && c.o.sel == r(200, 120, 900, 560))
        c.o.rightDown(p(5, 5))
        check("右键回到选区阶段", c.o.mode == .pick && c.o.bar.isEmpty)
        c.o.mouseMoved(p(20, 20))
        check("桌面上是整个显示器", c.o.hover == r(0, 0, 1400, 800))
        c.o.rightDown(p(5, 5))
        check("再按右键退出", c.got == .cancel)
    }

    print("选区")
    do {
        let c = Case()
        c.drag(1000, 600, 210, 160)
        check("向左上拖", c.o.sel == r(210, 160, 790, 440))
        c.save("2-ready.png")
        c.drag(400, 300, 410, 320)
        check("拖内部移动", c.o.sel == r(220, 180, 790, 440))
        c.drag(1010, 400, 1100, 400)
        check("拖边调大小", c.o.sel == r(220, 180, 880, 440))
        c.drag(1100, 620, 1110.5, 630.5)
        check("拖角动两边，精确到半个点（1 像素）", c.o.sel == r(220, 180, 890.5, 450.5))
        c.drag(220, 400, 1300, 400)
        check("拖过对边会翻转", c.o.sel == r(1110.5, 180, 189.5, 450.5))
        c.drag(1200, 300, 3000, 3000)
        check("移动时不会离开屏幕", c.o.sel == r(1400 - 189.5, 800 - 450.5, 189.5, 450.5))
        c.o.mouseMoved(p(1300, 700)); check("内部是移动光标", c.o.pointer == .move)
        c.o.mouseMoved(p(1210, 700)); check("左边是左右箭头", c.o.pointer == .horizontal)
        c.o.mouseMoved(p(1210, 350)); check("左上角是斜箭头", c.o.pointer == .fallingDiagonal)
        c.drag(100, 100, 300, 200)
        check("选区外按下重新框选", c.o.sel == r(100, 100, 200, 100))
        c.drag(100, 100, 102, 102)
        check("角上小幅移动也有效", c.o.sel == r(102, 102, 198, 98))
        c.drag(600, 300, 603, 303)
        check("移动不超过 4 点算单击，选中窗口", c.o.sel == r(200, 120, 900, 560))
        c.click(p(500, 300), clicks: 2)
        check("双击完成", c.got == .copy)
    }

    print("结果图片")
    for s: CGFloat in [1, 2] {
        let c = Case(scale: s)
        c.drag(230, 170, 630, 470)
        c.o.key(.enter)
        let shot = c.o.result()!, all = c.o.monitors[0].image
        check("\(Int(s)) 倍屏：尺寸正确", c.got == .copy && shot.image.width == Int(400 * s) && shot.image.height == Int(300 * s) && c.o.pixelSize == (Int(400 * s), Int(300 * s)))
        let a = bytes(shot.image), b = bytes(all), W = all.width, w = shot.image.width
        check("\(Int(s)) 倍屏：逐像素不变", (0..<shot.image.height).allSatisfy { y in
            let from = ((y + Int(170 * s)) * W + Int(230 * s)) * 4
            return a[(y * w * 4)..<((y + 1) * w * 4)] == b[from..<(from + w * 4)]
        })
    }

    print("屏幕边缘和键盘")
    do {
        let screen = r(0, 0, 1400, 800)
        var c = Case(notch: 32)
        c.drag(0, 0, 1399.99, 799.99)
        check("拖动能选到全屏", c.o.sel == screen)
        c.click("rect")
        check("全屏时工具栏和第二行都在屏幕内", screen.contains(c.o.bar) && screen.contains(c.o.sub) && !c.o.sub.isEmpty)
        c.save("3-full.png")
        c.click("mosaic"); check("马赛克没有颜色", c.o.center(of: "color") == nil && c.o.center(of: "size", 2) != nil)
        c.click("mosaic"); check("再点一次取消工具", c.o.tool == .none && c.o.sub.isEmpty)
        c.click("arrow"); c.click("size", 2); c.click("color", 3)
        check("粗细和颜色可选", c.o.size == 2 && c.o.color == 3)
        c.click("ok"); check("完成按钮", c.got == .copy)

        c = Case(); c.o.key(.selectAll)
        check("⌘A 选整个显示器", c.o.sel == screen && c.o.mode == .ready)

        c = Case(); c.drag(1300, 700, 1399.99, 799.99)
        check("角落选区的工具栏在屏幕内", c.o.sel == r(1300, 700, 100, 100) && screen.contains(c.o.bar))
        c.drag(1300, 700, 1400, 800)
        check("角拖到底仍有 1 像素", c.o.sel.width == 0.5 && c.o.sel.height == 0.5 && c.o.result()?.image.width == 1)

        c = Case(); c.drag(100, 5, 1300, 720); c.click("pen")
        check("下方放不下两行、上方也没空间时放进选区", c.o.bar.maxY <= c.o.sel.maxY && screen.contains(c.o.sub))
        c = Case(); c.drag(300, 300, 1300, 780)
        check("下方放不下就放上方", c.o.bar.maxY == 300 - 15)
        c = Case(notch: 32); c.drag(300, 80, 1300, 780)
        check("上方会碰到刘海时不放上方", c.o.bar.minY > 80)

        c = Case(); c.drag(300, 200, 700, 500)
        c.o.key(.arrow(dx: 1, dy: 0, resize: false)); c.o.key(.arrow(dx: 0, dy: -1, resize: false))
        check("方向键移动 1 像素", c.o.sel == r(300.5, 199.5, 400, 300))
        c.o.key(.arrow(dx: -1, dy: 1, resize: true))
        check("Shift+方向键改大小", c.o.sel == r(300.5, 199.5, 399.5, 300.5))
        c.o.key(.save); check("取消保存回到编辑", c.got == .save && c.o.mode == .ready && !c.o.busy)
        c.got = nil; c.saves = true; c.o.key(.save); c.o.key(.enter); check("保存成功后结束，不再响应", c.got == .save)

        c = Case()
        var warped: CGPoint?, hex: String?
        c.o.onWarp = { warped = $0 }; c.o.onCopyColor = { hex = $0 }
        c.o.mouseMoved(p(50, 50)); c.o.key(.arrow(dx: 1, dy: 0, resize: false))
        check("选区前方向键移动鼠标", warped == p(50.5, 50) && c.o.cur == p(50.5, 50))
        c.o.key(.color); check("C 复制颜色值 \(hex ?? "")", hex == "#3C6EA0" && c.o.toast != nil)
        c.o.sideButton(); check("没选区域时侧键退出", c.got == .cancel)
        c = Case(); c.drag(300, 200, 700, 500); c.o.sideButton(); check("选好区域时侧键完成", c.got == .copy)
        c = Case(); c.drag(300, 200, 700, 500); c.click("long"); check("长截图按钮", c.got == .long)
        c = Case(); c.drag(300, 200, 700, 500); c.click("cancel"); check("取消按钮", c.got == .cancel)
    }

    print("工具栏样式")
    do {
        let c = Case(1645, 1100)
        c.drag(11, 57, 1632, 905)
        let ok = c.o.center(of: "ok")!, no = c.o.center(of: "cancel")!
        check("按钮间隔 48，在选区下方 15，右边对齐", ok.x - no.x == 48 && c.o.bar.minY == 905 + 15 && c.o.bar.maxX == 1632 && c.o.bar.height == 48)
        check("只有规定的按钮，顺序正确", c.o.buttons.map(\.id) == ids)
        c.click("rect"); c.o.mouseMoved(c.o.center(of: "save")!)
        check("悬停显示名称，手形光标", c.o.hot != nil && c.o.pointer == .hand)
        c.save("4-toolbar.png")
        // Sharpness: from the bar into the outline of the square there must be no half-tone pixel.
        if let image = OverlayView(core: c.o, monitor: c.o.monitors[0]).snapshot() {
            let b = bytes(image), q = c.o.center(of: "text")!
            func red(_ x: Int) -> Int { Int(b[(Int(q.y * 2) * image.width + x) * 4 + 2]) }
            let row = (0..<5).map { red(Int((q.x - 9) * 2) - 1 + $0) }
            check("图标线条清晰 \(row)", abs(row[0] - 250) <= 1 && (1...3).allSatisfy { abs(row[$0] - 76) <= 2 } && abs(row[4] - 250) <= 1)
        }
    }

    print("两块屏幕，缩放不同，一块在主屏左上方")
    do {
        let main = Monitor(id: 1, frame: r(0, 0, 1400, 800), scale: 2, image: desk(1400, 800, 2))
        let left = Monitor(id: 2, frame: r(-1000, -100, 1000, 700), scale: 1, image: desk(1000, 700, 1))
        var c = Case([main, left], windows: [])
        c.o.mouseMoved(p(-950, -50))
        check("高亮只到左屏为止", c.o.hover == left.frame)
        c.drag(-900, 0, -700, 200); c.o.key(.enter)
        var a = c.o.result()!
        check("负坐标裁剪正确", c.o.sel == r(-900, 0, 200, 200) && a.image.width == 200 && a.scale == 1
              && bytes(a.image) == bytes(left.image.cropping(to: r(100, 100, 200, 200))!))
        c = Case([main, left], windows: [])
        c.drag(-100, 100, 100, 200); c.o.key(.enter)
        a = c.o.result()!
        let mainPart = a.image.cropping(to: r(200, 0, 200, 200))!
        check("跨屏选区按清晰的那块输出", a.image.width == 400 && a.image.height == 200 && a.scale == 2)
        check("跨屏时 2 倍屏部分逐像素不变", bytes(mainPart) == bytes(main.image.cropping(to: r(0, 200, 200, 200))!))
        c.save("5-left.png", 1); c.save("6-main.png", 0)
    }

    print("保存")
    do {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("SidesnipTests-\(getpid())")
        try! FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: d) }
        let shot = Shot(image: desk(300, 200, 2), scale: 2)
        for (ext, type) in [("png", UTType.png), ("jpg", .jpeg), ("bmp", .bmp)] {
            let f = d.appendingPathComponent("a.\(ext)")
            try? Saver.write(shot, to: f)
            let s = CGImageSourceCreateWithURL(f as CFURL, nil), i = s.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
            check("\(ext)：格式和尺寸正确", s.flatMap { CGImageSourceGetType($0) as String? } == type.identifier && i?.width == 600 && i?.height == 400)
            if ext != "jpg" { check("\(ext)：逐像素相同", i.map { bytes($0) == bytes(shot.image) } ?? false) }
        }
        check("默认文件名 \(Saver.defaultName())", Saver.defaultName(Date(timeIntervalSince1970: 0)).range(of: #"^截图_\d{8}_\d{6}$"#, options: .regularExpression) != nil)
    }

    print("速度")
    do {
        let c = Case(1470, 956), v = OverlayView(core: c.o, monitor: c.o.monitors[0])
        let t = ContinuousClock.now
        for i in 0..<200 { c.o.mouseMoved(p(300 + CGFloat(i) * 3, 300)); v.refresh(); v.flush() }
        let ms = (ContinuousClock.now - t) / .milliseconds(200)
        check(String(format: "移动一次鼠标的绘制 %.2f 毫秒", ms), ms < 8)
    }
}
