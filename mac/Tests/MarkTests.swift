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

    print("移动和拉伸")
    do {
        let c = Case()
        func box(_ i: Int = 0) -> CGRect { c.o.marks[i].box }
        func undo() { c.o.key(.undo) }
        c.drag(210, 160, 1050, 660)
        c.click("ellipse"); c.drag(400, 250, 600, 450)
        let start = r(400, 250, 200, 200)
        check("画圆，刚画完就选中", c.o.marks.count == 1 && box() == start && c.o.chosen === c.o.marks[0])
        c.o.mouseMoved(p(900, 600)); check("鼠标离开后仍然选中", c.o.shown == nil && c.o.chosen === c.o.marks[0])
        c.o.mouseMoved(p(470, 255)); check("碰到线：移动光标", c.o.shown === c.o.marks[0] && c.o.pointer == .move)
        c.o.mouseMoved(p(602, 350)); check("右边圆点：左右箭头", c.o.pointer == .horizontal)
        c.save("8-stretch.png")

        // All eight dots, on the frame around the circle, each pulled by 20, 10.
        let dots: [(CGFloat, CGFloat, CGRect)] = [(398, 248, r(420, 260, 180, 190)), (500, 248, r(400, 260, 200, 190)), (602, 248, r(400, 260, 220, 190)), (398, 350, r(420, 250, 180, 200)),
                                                  (602, 350, r(400, 250, 220, 200)), (398, 452, r(420, 250, 180, 210)), (500, 452, r(400, 250, 200, 210)), (602, 452, r(400, 250, 220, 210))]
        var all = true
        for (x, y, want) in dots {
            c.o.mouseMoved(p(500, 250))                 // touch the circle, so that the dots off its line can be used
            c.drag(x, y, x + 20, y + 10); all = all && c.o.marks.count == 1 && box() == want
            undo(); all = all && c.o.marks.count == 1 && box() == start
        }
        check("八个圆点各拉自己的边，撤销能退回", all)
        var moved = true
        for deg in [20.0, 65, 110, 160, 200, 250, 290, 340] {       // on the line, between the dots
            let x = 500 + (100 * cos(deg * .pi / 180)).rounded(), y = 350 + (100 * sin(deg * .pi / 180)).rounded()
            c.drag(x, y, x + 60, y + 30); moved = moved && c.o.marks.count == 1 && box() == r(460, 280, 200, 200)
            undo(); moved = moved && c.o.marks.count == 1 && box() == start
        }
        check("拖线上别的地方是整个移动，大小不变", moved)
        c.o.key(.redo); check("重做移动", box() == r(460, 280, 200, 200)); undo()
        c.click(p(430, 280)); check("只点一下不改变", c.o.marks.count == 1 && box() == start)
        c.o.key(.redo); check("也不影响重做", box() == r(460, 280, 200, 200)); undo()
        c.click(p(430, 280))
        c.drag(470, 330, 530, 380); check("选中时，在框里拖是移动", c.o.marks.count == 1 && box() == r(460, 300, 200, 200)); undo()

        // No place in or on the frame where something would be drawn by accident, while the circle is chosen and while it is not.
        var gaps = 0, gaps2 = 0, hollow = 0
        for on in [true, false] {
            c.click(p(900, 600)); if on { c.click(p(405, 300)) }
            for y in stride(from: CGFloat(248), through: 452, by: 2) { for x in stride(from: CGFloat(398), through: 602, by: 2) {
                c.o.mouseMoved(p(x, y))
                let takes = c.o.shown === c.o.marks[0] && c.o.pointer != .cross, deep = hypot(x - 500, y - 350) < 95
                if on && !takes { gaps += 1 }; if !on && !deep && !takes { gaps2 += 1 }; if !on && deep && !takes { hollow += 1 }
            } }
        }
        check("框和圆之间没有漏掉的地方：\(gaps)、\(gaps2)", gaps == 0 && gaps2 == 0)
        check("没选中时，圆里面空着", hollow > 3000 && c.o.chosen == nil)
        c.drag(470, 330, 530, 380); check("可以在大圆里再画小圆", c.o.marks.count == 2 && box() == start); undo()
        c.drag(410, 255, 440, 275); check("框和圆之间的角上拖动是移动", c.o.marks.count == 1 && box() == r(430, 270, 200, 200)); undo()

        c.click("rect"); check("换工具就取消选中", c.o.chosen == nil)
        c.drag(800, 250, 900, 350)
        c.drag(825, 250, 805, 290); check("方框：拖上边的线是移动", box(1) == r(780, 290, 100, 100))
        c.drag(778, 340, 938, 340); check("拉过对边会翻转", box(1) == r(880, 290, 60, 100))
        c.drag(430, 280, 410, 270); check("选着矩形工具也能移动圆", box() == r(380, 240, 200, 200))
        c.click("arrow"); c.drag(300, 600, 500, 600); c.drag(507, 600, 567, 520)
        check("箭头可以移动箭尖", c.o.marks.count == 3 && c.o.marks[2].points == [p(300, 600), p(560, 520)])
        c.drag(430, 560, 440, 580); check("拖箭杆是整个移动", c.o.marks.count == 3 && c.o.marks[2].points == [p(310, 620), p(570, 540)])

        // The other tools work on top of shapes and leave them alone.
        let was = box(), sel = c.o.sel
        var n = c.o.marks.count
        c.o.mouseMoved(p(480, 240)); check("选着图形工具时有圆点", c.o.shown === c.o.marks[0])
        for id in ["pen", "mosaic"] {
            c.click(id)
            c.o.mouseMoved(p(480, 240)); let quiet = c.o.shown == nil && c.o.chosen == nil && c.o.pointer == .cross
            c.drag(480, 240, 520, 300); c.drag(580, 340, 620, 340); n += 2
            check("\(id == "pen" ? "画笔" : "马赛克")从圆的线上起笔，圆不变", quiet && c.o.marks.count == n && box() == was)
        }
        c.click("text"); c.o.mouseMoved(p(480, 240)); check("文字工具不碰图形", c.o.shown == nil && c.o.pointer == .text)
        c.click(p(480, 240)); check("可以在圆的线上打字", c.o.typing == p(480, 240) && box() == was); c.o.finishText(keep: false)
        c.click("text"); c.o.mouseMoved(p(480, 240)); check("没选工具时没有圆点", c.o.shown == nil)
        c.drag(480, 240, 490, 245); check("没选工具时拖动的是选区", box() == was && c.o.sel == sel.offsetBy(dx: 10, dy: 5))

        c.click("rect"); c.drag(560, 300, 700, 400); c.drag(900, 500, 940, 540); let top = c.o.marks.count - 2
        c.drag(560, 360, 550, 360); check("重叠时取最上面的", c.o.marks[top].box == r(550, 300, 140, 100) && box() == was)
        c.o.key(.enter)
        let a = bytes(c.o.result()!.image)
        check("圆点不在结果里", !stride(from: 0, to: a.count, by: 4).contains { a[$0] == 255 && a[$0 + 1] == 119 && a[$0 + 2] == 22 })
    }

    print("圆点和虚线框在图形外面")
    for s: CGFloat in [1, 2] {
        let c = Case(scale: s)
        func shot() -> Picture { Picture(OverlayView(core: c.o, monitor: c.o.monitors[0]).snapshot()!) }
        let accent: UInt32 = 0x1677FF
        c.drag(210, 160, 1050, 660)
        for id in ["rect", "ellipse", "arrow"] {
            c.click(id)
            for z in 0..<3 {
                c.click("size", z); c.drag(400, 250, 620, 430); c.o.mouseMoved(p(900, 600))
                let m = c.o.marks[0], with = shot(), f = m.frame(in: c.o.area), hs = m.handles(in: c.o.area), pad = Mark.widths[z] / 2 + 0.5
                c.click(p(900, 600)); let without = shot()
                var ink = 0, covered = 0, dots = 0, dash = 0
                for y in Int(220 * s)..<Int(460 * s) { for x in Int(370 * s)..<Int(650 * s) {
                    let old = without[x, y], now = with[x, y], near = hs.contains { abs(CGFloat(x) / s - $0.at.x) <= 7 && abs(CGFloat(y) / s - $0.at.y) <= 7 }
                    if old == 0xFA5151 { ink += 1; if old != now && !near { covered += 1 } }
                    if now == accent && old != accent { if near { dots += 1 } else { dash += 1 } }
                } }
                let centred = id == "arrow" ? hs.count == 2 : hs.count == 8 && hs.allSatisfy { [f.minX, f.midX, f.maxX].contains($0.at.x) && [f.minY, f.midY, f.maxY].contains($0.at.y) }
                check("\(Int(s)) 倍屏 \(id) 粗细 \(z + 1)：框贴着线、穿过圆点，没盖住线（\(ink) 像素）",
                      f == m.box.insetBy(dx: -pad, dy: -pad) && centred && ink > 300 && covered == 0 && dots > 80 && (id == "arrow") == (dash == 0))
                if s == 2 && z == 1 { c.o.key(.undo); c.o.key(.redo); c.click(p(400, 340)); c.o.mouseMoved(p(900, 600)); c.save("14-dots-\(id).png") }
                c.o.key(.undo)
            }
        }
        // At the edge of the region the dots stay inside it and can still be used.
        c.click("rect"); c.click("size", 0); c.drag(211, 161, 400, 300)
        check("贴着选区角画，圆点中心都在选区里", c.o.marks[0].handles(in: c.o.area).allSatisfy { c.o.sel.contains($0.at) })
        c.save("15-corner.png")
        c.drag(210, 160, 240, 180); check("角上的圆点能用", c.o.marks[0].box == r(241, 181, 159, 119)); c.o.key(.undo)
        c.click(p(211, 230)); c.drag(205, 155, 235, 175); check("露在选区外的半个圆点也能用", c.o.marks[0].box == r(241, 181, 159, 119))
        c.drag(700, 400, 712, 412)
        c.drag(706, 406, 746, 426); check("很小的方框也能移动", c.o.marks[1].box == r(740, 420, 12, 12))
        c.drag(754, 434, 774, 444); check("也能拉角", c.o.marks[1].box == r(740, 420, 32, 22))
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
