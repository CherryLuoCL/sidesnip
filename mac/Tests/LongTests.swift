import AppKit

func longTests() {
    func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    func image(_ q: Picture) -> CGImage {
        CGContext(data: q.px.p, width: q.w, height: q.h, bitsPerComponent: 8, bytesPerRow: q.w * 4, space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!.makeImage()!
    }

    print("长图编辑")
    do {
        let long = page(700, 3000, 2), shot = Shot(image: image(long), scale: 2), region = r(300, 60, 700, 600)
        let c = Case([Monitor(id: 1, frame: r(0, 0, 1400, 900), scale: 2, image: desk(1400, 900, 2))], long: shot, region: region)
        check("直接进入编辑，没有长截图按钮", c.o.mode == .ready && c.o.sel == region && c.o.center(of: "long") == nil && c.o.pixelSize == (1400, 6000))
        c.click("rect"); c.drag(400, 200, 600, 300)
        c.o.key(.pageDown); c.o.key(.pageDown)
        check("PageDown 滚动", c.o.scroll == 1080)
        c.drag(400, 200, 600, 300); c.drag(600, 250, 700, 250)
        check("滚动后也能画和拉伸，坐标按图片计算", c.o.marks.count == 2 && c.o.marks[1].box == r(100, 1220, 300, 100))
        c.click("mosaic"); c.click("size", 2); c.drag(430, 400, 700, 400)
        c.save("9-long-edit.png")
        c.click("text"); c.o.typed = { "长图文字" }; c.click(p(500, 500)); c.o.scroll(to: 1200)
        check("滚动前先放好正在输入的文字", c.o.typing == nil && c.o.marks.last!.points[0] == p(200, 1520))
        c.o.key(.end); check("End 到底", c.o.scroll == 2400)
        c.o.key(.arrow(dx: 0, dy: -1, resize: false)); check("方向键滚动", c.o.scroll == 2320)
        c.o.key(.home); check("Home 到顶", c.o.scroll == 0)
        c.o.rightDown(p(500, 300)); check("右键不起作用", c.o.mode == .ready && c.got == nil && c.o.marks.count == 4)
        c.click("text"); c.drag(350, 60, 500, 40); check("选区不能移动或调大小", c.o.sel == region)
        c.o.key(.selectAll); check("⌘A 不起作用", c.o.sel == region)
        c.o.key(.enter)
        let out = c.o.result()!.image, q = Picture(out)
        func red(_ x: Int, _ y: Int) -> Bool { let v = q[x * 2, y * 2]; return v >> 16 > 200 && v >> 8 & 255 < 120 }
        check("输出整张长图", c.got == .copy && out.width == 1400 && out.height == 6000)
        check("标注在画的位置上，滚动前后都对", red(100, 190) && red(100, 1270) && red(400, 1270))
        var wrong = 0
        for y in 0..<6000 { for x in 0..<1400 where q[x, y] != long[x, y] {
            if !c.o.marks.contains(where: { $0.bounds.contains(p(CGFloat(x) / 2, CGFloat(y) / 2)) }) { wrong += 1 }
        } }
        check("其余地方逐像素不变", wrong == 0)
        // Mosaic from the picture itself, not from the screen behind it.
        let block = q[(200) * 2, 1420 * 2], sum = (0..<24).flatMap { y in (0..<24).map { x in Int(long[384 + x, 2832 + y] & 255) } }.reduce(0, +) / 576
        check("马赛克取长图的像素", Int(block & 255) == sum)

        let short = Case([Monitor(id: 1, frame: r(0, 0, 1400, 900), scale: 2, image: desk(1400, 900, 2))], long: Shot(image: image(page(700, 200, 2)), scale: 2), region: region)
        check("没怎么滚动时不出现滚动条", short.o.sel.height == 200 && short.o.scrollBar.isEmpty)
    }

    print("长图编辑的速度")
    do {
        let tall = Picture(2400, 30000) { _ in }
        for y in 0..<30000 { let v = UInt32(y * 7 & 255) * 0x010101; for x in 0..<2400 { tall.px.p[y * 2400 + x] = 0xFF000000 | v } }
        let c = Case([Monitor(id: 1, frame: r(0, 0, 1470, 956), scale: 2, image: desk(1470, 956, 2))], long: Shot(image: image(tall), scale: 2), region: r(100, 40, 1200, 850))
        let v = OverlayView(core: c.o, monitor: c.o.monitors[0])
        var t = ContinuousClock.now
        _ = c.o.mosaic
        let blocks = (ContinuousClock.now - t) / .milliseconds(1)
        c.click("rect"); c.drag(200, 100, 900, 800)
        t = .now
        for i in 1...60 { c.o.scroll(to: CGFloat(i) * 37); v.refresh(); v.flush() }
        let each = (ContinuousClock.now - t) / .milliseconds(60)
        t = .now
        let done = c.o.result()
        check(String(format: "3 万行长图：滚动每次 %.1f 毫秒，马赛克准备 %.0f 毫秒，输出 %.0f 毫秒", each, blocks, (ContinuousClock.now - t) / .milliseconds(1)),
              each < 8 && blocks < 400 && done?.image.height == 30000)
    }

    print("长截图界面的位置")
    do {
        let mon = r(0, 0, 2560, 1440)
        let ok = [r(795, 0, 1279, 1391), r(1500, 100, 1050, 900), r(100, 100, 300, 200), mon, r(0, 700, 2500, 700)].allSatisfy { q in
            let v = LongShot.previewRect(q, mon)
            return mon.contains(v) && v.width >= 150 && v.height >= 150 && (!v.intersects(q) || q.width > 2300)
        }
        let v = LongShot.previewRect(r(795, 0, 1279, 1391), mon)
        check("预览在屏幕内，有空间时在选区旁边", ok && v.minX == 2084 && v.width == 383)
        let big = r(200, 100, 800, 600), small = r(1000, 700, 120, 80)
        check("按钮在选区右上角，选区太小时放外面", LongShot.barRect(big, mon) == r(788, 100, 212, 48) && !LongShot.barRect(small, mon).intersects(small))
        check("底边的小选区，按钮放上方", LongShot.barRect(r(1000, 1350, 120, 90), mon) == r(908, 1292, 212, 48))
        for q in [big, small, mon, r(0, 0, 500, 1440)] {
            let parts = LongShot.around(q, mon), area = parts.reduce(0) { $0 + $1.width * $1.height }
            check("变暗层围住选区、不盖住它", !parts.contains { $0.intersects(q) } && area + q.width * q.height == mon.width * mon.height)
        }
        check("别的屏幕整块变暗", LongShot.around(big, r(-1000, 0, 1000, 800)) == [r(-1000, 0, 1000, 800)])
    }

    print("按钮条")
    do {
        let bar = LongBar(size: CGSize(width: 212, height: 48)) { _ in }, rep = bar.bitmapImageRepForCachingDisplay(in: bar.bounds)!
        bar.cacheDisplay(in: bar.bounds, to: rep)
        let q = Picture(rep.cgImage!), k = q.w / 212
        /// Rows of a button that have ink, at the given distance from its centre.
        func ink(_ i: Int, _ x: CGFloat) -> [CGFloat] {
            (8 * k..<40 * k).filter { y in let v = q[Int((28 + 52 * CGFloat(i) + x) * CGFloat(k)), y]; return v & 255 < 200 || v >> 16 < 200 }.map { CGFloat($0) / CGFloat(k) - 24 }
        }
        check("四个图标都画出来了", (0..<4).allSatisfy { i in stride(from: CGFloat(-7), through: 7, by: 0.5).contains { !ink(i, $0).isEmpty } })
        check("对勾朝上：最低点在左侧", (ink(3, -2.4).max() ?? -9) > 4 && (ink(3, 7).min() ?? 9) < -3)
        check("保存的箭头朝下", (ink(1, 0).min() ?? 9) < -8)
    }

    print("拼接线程")
    for s in [1, 2] {
        let h = 600 * s, q = page(700, 3000, s)
        /// Frames at the given positions, delivered like a display does; the pause is in milliseconds.
        func run(_ ys: [Int], every ms: Double, then: (Joiner) -> Void = { _ in }) -> (CGImage?, Joiner, Int) {
            let fs = ys.map { frame(q, h, $0, s) }, j = Joiner(width: q.w, height: h, scale: s, thumbWidth: 200)
            var shown = 0
            j.onPreview = { shown += 1 }
            let start = DispatchTime.now().uptimeNanoseconds
            for (i, f) in fs.enumerated() {
                while Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6 < Double(i) * ms { usleep(200) }
                guard let b = j.take() else { continue }
                memcpy(b.p, f.px.p, f.px.count * 4)
                j.offer(b)
            }
            then(j)
            return (j.finish(space: space), j, shown)
        }
        let down = Array(stride(from: 0, through: 2400 * s, by: 40 * s))
        var (i, j, shown) = run(down, every: 8.3)
        check("\(s) 倍屏 120 帧/秒：\(i?.height ?? 0) 行，丢失 \(j.stats.lost)，预览刷新 \(shown) 次", i?.height == 3000 * s && j.stats.lost == 0 && shown > 5)
        check("逐像素相同", i.map { same(Picture($0), q, 0, 3000 * s) } ?? false)
        (i, j, _) = run(Array(repeating: 0, count: 20) + down, every: 1)
        check("突发 1000 帧/秒也不丢，相同的帧不处理", i?.height == 3000 * s && j.stats.lost == 0 && j.stats.captured == down.count)
        (i, j, _) = run([0, 100, 1500].map { $0 * s }, every: 20) { j in
            usleep(150_000)
            let rows = j.thumb.read { _, n, _ in n }
            check("跳得太远时不提示，预览停住", j.hint == nil && j.stats.lost == 1 && abs(rows - 200) <= 1)
        }
        (i, j, _) = run([0, 100, 1500, 200].map { $0 * s }, every: 20)
        check("滚回来就接上，内容正确", i?.height == 800 * s && same(Picture(i!), q, 0, 800 * s))
        (i, j, _) = run([0, 100, 1500, 200, 300, 400].map { $0 * s }, every: 5)
        check("一帧没对上，后面照常拼", i?.height == 1000 * s && j.stats.lost == 1 && same(Picture(i!), q, 0, 1000 * s))
        (i, j, _) = run([1000, 1100, 1000].map { $0 * s }, every: 10) { j in
            usleep(250_000)
            let equal = j.thumb.read { _, n, f in abs(n - 700 * 200 / 700) <= 1 && abs(f - 300 * 200 / 700) <= 2 }
            check("停下后预览跟上", equal && j.quiet > 0.2)
        }
        (i, j, _) = run([], every: 1)
        check("一帧都没有时不崩溃", i == nil)
    }
}
