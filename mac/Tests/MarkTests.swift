import AppKit

func markTests() {
    func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    print("标注")
    do {
        let c = Case()
        c.drag(220, 180, 1100, 620)
        c.click("rect"); c.drag(250, 200, 420, 260)
        c.click("ellipse"); c.click("color", 3); c.drag(450, 200, 620, 270)
        c.click("arrow"); c.click("size", 1); c.click("color", 0); c.drag(900, 420, 700, 260)
        c.click("pen"); c.click("color", 2); c.drag(260, 520, 500, 560)
        c.click("mosaic"); c.click("size", 2); c.drag(260, 400, 560, 400)
        c.click("text"); c.click("size", 1); c.click("color", 0)
        c.o.typed = { "重点看这里 OK\n第二行  \n" }
        c.o.mouseDown(p(640, 540)); c.o.mouseUp(p(640, 540))
        check("点一下出现文字框", c.o.typing == p(640, 540) && c.o.marks.count == 5 && c.o.canUndo)
        c.click(p(300, 300))
        check("点别处确定，六个标注都在", c.o.typing == nil && c.o.marks.map(\.tool) == [.rect, .ellipse, .arrow, .pen, .mosaic, .text])
        check("文字末尾空白去掉", c.o.marks[5].text == "重点看这里 OK\n第二行")
        c.save("7-marks.png")
        let g = c.o.marks[5].grip
        c.o.mouseMoved(p(g.midX, g.midY)); check("文字上是移动光标", c.o.pointer == .move)
        c.drag(g.midX, g.midY, g.midX + 100, g.midY - 30)
        check("选着工具时可以拖动文字", c.o.marks.count == 6 && c.o.marks[5].grip == g.offsetBy(dx: 100, dy: -30))
        c.o.key(.undo); check("撤销移动，一次拖动算一步", c.o.marks[5].grip == g)
        c.click("undo"); c.o.key(.undo)
        check("撤销按钮和 ⌘Z 各退一步", c.o.marks.count == 4)
        c.o.key(.redo); check("重做", c.o.marks.count == 5 && c.o.marks[4].tool == .mosaic)
        c.click(p(300, 300)); c.o.finishText(keep: false)
        check("Esc 放弃文字", c.o.marks.count == 5 && c.o.typing == nil)
        c.o.typed = { "  \n" }; c.click(p(300, 300)); c.click(p(500, 300))
        check("空文字不留下标注", c.o.marks.count == 5)
        c.click("text")
        c.o.mouseMoved(p(20, 20)); c.drag(20, 20, 150, 100)
        check("有标注时，选区外按下不会重新框选", c.o.sel == r(220, 180, 880, 440) && c.o.marks.count == 5)
        c.o.key(.selectAll); check("有标注时 ⌘A 不起作用", c.o.sel == r(220, 180, 880, 440))

        c.o.key(.enter)
        let shot = c.o.result()!, a = bytes(shot.image), full = bytes(c.o.monitors[0].image), W = c.o.monitors[0].image.width, w = shot.image.width
        func same(_ x: Int, _ y: Int) -> Bool {      // global pixels
            let i = ((y - 360) * w + x - 440) * 4, j = (y * W + x) * 4
            return a[i..<(i + 4)] == full[j..<(j + 4)]
        }
        check("尺寸不变", c.got == .copy && w == 1760 && shot.image.height == 880)
        // Everything farther from the marks than they can reach is the untouched picture.
        let reach = c.o.marks.map { m in m.bounds }
        var wrong = 0, changed = 0
        for y in stride(from: 360, to: 1240, by: 1) { for x in stride(from: 440, to: 2200, by: 1) where !same(x, y) {
            changed += 1
            if !reach.contains(where: { $0.contains(p(CGFloat(x) / 2, CGFloat(y) / 2)) }) { wrong += 1 }
        } }
        check("没标注的地方逐像素不变（改了 \(changed) 像素）", wrong == 0 && changed > 1000)
        let m = c.o.marks[4], blockOK = stride(from: 288 * 2, to: 540 * 2, by: 24).allSatisfy { x0 in
            let i = ((800 - 360) * w + x0 - 440) * 4
            return (0..<24).allSatisfy { a[(i + $0 * 4)..<(i + $0 * 4 + 4)] == a[i..<(i + 4)] }
        }
        check("马赛克是 12 点见方的色块", m.width == 45 && blockOK)
    }

    print("马赛克取原图")
    do {
        let c = Case()
        c.drag(220, 180, 1100, 620)
        c.click("mosaic"); c.click("size", 2); c.drag(300, 400, 500, 400)
        let before = bytes(c.o.result()!.image)
        c.o.key(.undo)
        c.click("rect"); c.click("size", 2); c.drag(330, 395, 480, 405)
        c.click("mosaic"); c.drag(300, 400, 500, 400)
        check("盖住旧标注后与直接打码相同", bytes(c.o.result()!.image) == before)
    }

    print("形状")
    do {
        var c = Case()
        c.drag(210, 160, 1050, 660)
        c.click("rect"); c.drag(400, 250, 500, 320, shift: true)
        check("按住 Shift 是正方形", c.o.marks[0].box == r(400, 250, 100, 100))
        c.drag(600, 300, 601, 301); check("太小的形状不算", c.o.marks.count == 1)
        for s: CGFloat in [1, 2] {
            c = Case(scale: s)
            c.drag(210, 160, 1050, 660); c.click("rect"); c.drag(700, 250, 900, 350)
            let i = c.o.result()!.image, b = bytes(i), y = Int((300 - 160) * s)
            let row = (Int((696 - 210) * s)..<Int((704 - 210) * s)).map { x in Array(b[((y * i.width + x) * 4)..<((y * i.width + x) * 4 + 3)]) }
            let line = row.filter { $0 == [81, 81, 250] }.count, plain = row.filter { $0 == [255, 255, 255] }.count
            check("\(Int(s)) 倍屏：矩形边线正好 3 点宽，没有灰边", line == Int(3 * s) && line + plain == row.count)
        }
    }

    print("拉伸")
    do {
        let c = Case()
        func box(_ i: Int = 0) -> CGRect { c.o.marks[i].box }
        c.drag(210, 160, 1050, 660)
        c.click("ellipse"); c.drag(400, 250, 600, 450)
        let start = r(400, 250, 200, 200)
        check("画圆，刚画完就有控制点", c.o.marks.count == 1 && box() == start && c.o.shown === c.o.marks[0])
        c.o.mouseMoved(p(900, 600)); check("鼠标离开后没有控制点", c.o.shown == nil)
        c.o.mouseMoved(p(600, 350)); check("碰到右边：显示控制点，左右箭头", c.o.shown === c.o.marks[0] && c.o.pointer == .horizontal)
        c.save("8-stretch.png")
        c.o.mouseMoved(p(610, 350)); check("离外框 12 以内仍显示", c.o.shown != nil)
        c.o.mouseMoved(p(613, 350)); check("超过 12 消失", c.o.shown == nil)
        c.drag(600, 350, 700, 380); check("选着圆工具拉右边，只变宽", c.o.marks.count == 1 && box() == r(400, 250, 300, 200))
        c.drag(550, 250, 560, 200); check("拉上边变高", box() == r(400, 200, 300, 250))
        c.drag(700, 450, 720, 480); check("拉角动两边", box() == r(400, 200, 320, 280))
        c.drag(520, 300, 600, 360); check("在圆内部按下是画新的", c.o.marks.count == 2)
        c.o.key(.undo); c.o.key(.undo); check("撤销一次拉伸", c.o.marks.count == 1 && box() == r(400, 200, 300, 250))
        c.o.key(.undo); c.o.key(.undo); check("逐步退回刚画好的圆", box() == start)
        c.o.key(.redo); check("重做拉伸", box().width == 300)
        c.o.key(.undo)
        c.click(p(600, 350)); check("只点一下不改变", box() == start)
        c.o.key(.redo); check("也不影响重做", box().width == 300); c.o.key(.undo)

        c.click("rect"); c.drag(800, 250, 900, 350)
        c.drag(850, 350, 850, 420); check("矩形拉下边", box(1) == r(800, 250, 100, 170))
        c.drag(800, 300, 960, 300); check("拉过对边会翻转", box(1) == r(900, 250, 60, 170))
        c.drag(400, 350, 350, 350); check("选着矩形工具也能拉圆", box() == r(350, 250, 250, 200))
        c.click("arrow"); c.drag(300, 600, 500, 600); c.drag(500, 600, 560, 520)
        check("箭头可以移动箭尖", c.o.marks.count == 3 && c.o.marks[2].points == [p(300, 600), p(560, 520)])
        c.drag(300, 600, 320, 560); check("也可以移动箭尾", c.o.marks[2].points == [p(320, 560), p(560, 520)])
        c.click("arrow")
        let sel = c.o.sel
        c.drag(600, 350, 640, 350); check("没选工具也能拉，选区不动", c.o.sel == sel && box().width == 290)
        c.click("rect"); c.drag(560, 300, 700, 400); c.click("rect")
        c.drag(560, 350, 540, 350); check("重叠时取最上面的", c.o.marks[3].box == r(540, 300, 160, 100) && box().width == 290)
        c.o.mouseMoved(p(620, 300)); check("此时控制点显示着", c.o.shown != nil)
        c.o.key(.enter)
        let a = bytes(c.o.result()!.image)
        check("控制点不在结果里", !stride(from: 0, to: a.count, by: 4).contains { a[$0] == 255 && a[$0 + 1] == 119 && a[$0 + 2] == 22 })
    }

    print("右键清空")
    do {
        let c = Case()
        c.drag(210, 160, 1050, 660); c.click("pen"); c.drag(300, 300, 400, 400)
        c.o.rightDown(p(500, 500))
        check("清空标注，回到选区阶段", c.o.marks.isEmpty && !c.o.canUndo && c.o.mode == .pick && c.o.tool == .none)
    }

    print("标注速度")
    do {
        let c = Case(1470, 956), v = OverlayView(core: c.o, monitor: c.o.monitors[0])
        func ms(_ n: Int, _ f: (Int) -> Void) -> Double {
            let t = ContinuousClock.now
            for i in 0..<n { f(i); v.refresh(); v.flush() }
            return (ContinuousClock.now - t) / .milliseconds(n)
        }
        c.drag(0, 0, 1469.99, 955.99)
        c.click("mosaic"); c.click("size", 2)
        c.o.mouseMoved(p(100, 100)); c.o.mouseDown(p(100, 100))
        let first = ms(1) { _ in c.o.mouseMoved(p(104, 104)) }
        let brush = ms(400) { i in c.o.mouseMoved(p(100 + CGFloat(i * 7 % 1200), 100 + CGFloat(i) * 1.7)) }
        c.o.mouseUp(p(800, 700))
        c.click("rect"); c.drag(20, 20, 1200, 700)
        c.o.mouseMoved(p(1200, 300)); c.o.mouseDown(p(1200, 300))
        let pull = ms(100) { i in c.o.mouseMoved(p(1200 - CGFloat(i), 300)) }
        check(String(format: "马赛克首次 %.0f 毫秒，之后每次移动 %.1f；大图上拉伸每次 %.1f", first, brush, pull), first < 120 && brush < 16 && pull < 16)
    }
}
