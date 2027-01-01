import AppKit

/// Joining, tested with synthetic pages only. `s` is the number of pixels per point: everything is run for ordinary and Retina displays.
let space = CGColorSpace(name: CGColorSpace.sRGB)!

final class Picture {
    let w: Int, h: Int, px: Pixels
    init(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) {
        self.w = w; self.h = h
        px = Pixels(w * h, 0xFFFFFFFF)
        let g = CGContext(data: px.p, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                          bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        g.translateBy(x: 0, y: CGFloat(h)); g.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: true)
        draw(g)
        NSGraphicsContext.current = nil
    }
    convenience init(_ i: CGImage) { self.init(i.width, i.height) { $0.drawUpright(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)) } }
    subscript(x: Int, y: Int) -> UInt32 { px.p[y * w + x] & 0xFFFFFF }
    func fill(_ x: Int, _ y: Int, _ fw: Int, _ fh: Int, _ c: UInt32) {
        let x0 = max(0, x), x1 = min(w, x + fw), y0 = max(0, y), y1 = min(h, y + fh)
        if x1 <= x0 || y1 <= y0 { return }
        for r in y0..<y1 { for k in x0..<x1 { px.p[r * w + k] = 0xFF000000 | c } }
    }
    /// Rows of another picture; rows outside of it get the given colour.
    func paste(_ from: Picture, y: Int, atX x: Int = 0, atY: Int = 0, rows: Int? = nil, blank: UInt32 = 0xFFFFFF) {
        for r in 0..<(rows ?? h - atY) {
            if y + r >= 0 && y + r < from.h { memcpy(px.p + (atY + r) * w + x, from.px.p + (y + r) * from.w, min(from.w, w - x) * 4) }
            else { fill(x, atY + r, min(from.w, w - x), 1, blank) }
        }
    }
}

struct Rng { var v: UInt64; mutating func next(_ n: Int) -> Int { v = v &* 6364136223846793005 &+ 1442695040888963407; return Int((v >> 33) % UInt64(n)) } }

func text(_ t: String, _ x: Int, _ y: Int, _ size: Int, _ c: NSColor = .black) {
    (t as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: CGFloat(size)), .foregroundColor: c])
}

func page(_ w: Int, _ h: Int, _ s: Int) -> Picture {
    Picture(w * s, h * s) { _ in
        var r = Rng(v: 5), y = 60, i = 0
        while y < h - 60 {
            text("段落 \(i) 长截图拼接 \(100000 + r.next(900000)) lorem ipsum", (130 + r.next(3) * 20) * s, y * s, 16 * s)
            y += r.next(4) == 0 ? 70 : 28; i += 1
        }
    }
}

private let steel: UInt32 = 0x4682B4, slate: UInt32 = 0x2F4F4F

/// What a window of w × h shows of the page; with a fixed title, foot and a moving scroll bar if wanted. All in pixels.
func frame(_ p: Picture, _ h: Int, _ y: Int, _ s: Int, chrome: Bool = false, moving: Int = 0) -> Picture {
    let f = Picture(p.w, h) { _ in }
    f.paste(p, y: y)
    if chrome {
        f.fill(0, -moving, f.w, 50 * s, steel)
        f.fill(0, h - 40 * s - moving, f.w, 40 * s, slate)
        if moving > 0 { f.fill(0, h - moving, f.w, moving, 0xFFFFFF) }
        if moving < 0 { f.fill(0, 0, f.w, -moving, 0xFFFFFF) }
        f.fill(f.w - 12 * s, 0, 12 * s, h, 0xD3D3D3)
        f.fill(f.w - 12 * s, y * h / p.h, 12 * s, 60 * s, 0x808080)
    }
    return f
}

func same(_ a: Picture, _ b: Picture, _ from: Int, _ to: Int, shift: Int = 0, skipRight: Int = 0) -> Bool {
    if to > a.h || to + shift > b.h || a.w != b.w { print("        高度不够：\(a.h) / \(b.h)"); return false }
    for y in from..<to { for x in 0..<(a.w - skipRight) where a[x, y] != b[x, y + shift] { print("        第一处不同：\(x),\(y)"); return false } }
    return true
}

func picture(_ st: Stitcher) -> Picture { Picture(st.result(space: space)!) }

func stitchTests() {
    let shots = ProcessInfo.processInfo.environment["SIDESNIP_SHOTS"]
    func save(_ p: Picture, _ name: String) {
        guard let shots else { return }
        let g = CGContext(data: p.px.p, width: p.w, height: p.h, bitsPerComponent: 8, bytesPerRow: p.w * 4, space: space,
                          bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        try! Clipboard.encode(g.makeImage()!, as: .png, scale: 1)!.write(to: URL(fileURLWithPath: shots).appendingPathComponent(name))
    }

    if runs("join") { for s in [1, 2] {
        print("拼接，\(s) 倍屏")
        let w = 700 * s, h = 600 * s, p = page(700, 3000, s)
        var st = Stitcher(width: w, height: h, scale: s), lost = false
        for y in [0, 0, 100, 220, 340, 300, 180, 340, 460, 700, 1000, 1003, 1300, 1650, 2000, 2350, 2400] where st.add(frame(p, h, y * s, s).px) == .lost { lost = true }
        check("普通页面：\(st.rows) 行", !lost && st.rows == 3000 * s)
        check("与原页面逐像素相同", same(picture(st), p, 0, 3000 * s))

        st = Stitcher(width: w, height: h, scale: s); lost = false
        for y in stride(from: 0, through: 2400, by: 150) where st.add(frame(p, h, y * s, s, chrome: true).px) == .lost { lost = true }
        let r = picture(st)
        check("固定标题和底栏：\(st.rows) 行", !lost && st.rows == 3000 * s)
        check("标题和底栏各只出现一次，中间逐像素相同", same(r, p, 50 * s, 2960 * s, skipRight: 24 * s) && r[300, 10] == steel && r[300, r.h - 10] == slate)
        save(r, "long-chrome-\(s)x.png")

        for up in [false, true] {
            st = Stitcher(width: w, height: h, scale: s); lost = false
            for k in stride(from: 0, through: 2400, by: 120) {
                let y = (up ? 2400 - k : k) * s, f = frame(p, h, y, s, chrome: true)
                if y > 0 { f.fill(0, 47 * s, w, 3 * s, 0x203040) }                         // only once it has moved
                if y < 2400 * s { f.fill(0, h - 40 * s, w, 3 * s, 0x807060) }
                if st.add(f.px) == .lost { lost = true }
            }
            check("标题和底栏在滚动后才出现阴影，向\(up ? "上" : "下")滚：不会印进中间", !lost && st.rows == 3000 * s && same(picture(st), p, 50 * s, 2960 * s, skipRight: 24 * s))
        }

        // Buttons that float over the page: one fades in at the top, one sits at the bottom.
        for up in [false, true] {
            st = Stitcher(width: w, height: h, scale: s); lost = false
            var steps = [0]                                                    // fast, then gliding to a stop, again and again
            while steps.last! < 2400 { steps.append(min(2400, steps.last! + [90, 80, 60, 40, 24, 12, 6, 2][(steps.count - 1) % 8])) }
            for k in steps {
                let y = (up ? 2400 - k : k) * s, f = frame(p, h, y, s)
                if k > 300 && k < 2200 {
                    let v = UInt32(max(90, 230 - (k - 300) / 4)) * 0x010101
                    f.fill(140 * s, 20 * s, 60 * s, 44 * s, v); f.fill(150 * s, 30 * s, 40 * s, 24 * s, 0xFFFFFF)
                }
                if k > 0 && k < 2200 { f.fill(300 * s, h - 90 * s, 50 * s, 50 * s, 0x1677FF) }
                if st.add(f.px) == .lost { lost = true }
            }
            // The one at the bottom has a trail above it, if anything, when the scrolling ends while it is there.
            let part = Stitcher(width: w, height: h, scale: s)
            for k in steps where k < 1500 {
                let y = (up ? 2400 - k : k) * s, f = frame(p, h, y, s)
                f.fill(300 * s, up ? 40 * s : h - 90 * s, 50 * s, 50 * s, 0x1677FF)
                _ = part.add(f.px)
            }
            _ = part.settle()
            let q = picture(part), blue = (0..<q.h).filter { q[320 * s, $0] == 0x1677FF }.count
            check("停在中途时，悬浮按钮只出现一次", blue == 50 * s)
            check("悬浮按钮不会印进长图，向\(up ? "上" : "下")", !lost && st.rows == 3000 * s && same(picture(st), p, 0, 3000 * s))
        }
        // A box fixed at the bottom, with something moving in it: its border must not be taken for a side pane.
        do {
            st = Stitcher(width: w, height: h, scale: s)
            for k in stride(from: 0, through: 2400, by: 50) {
                let f = frame(p, h, k * s, s)
                if k > 0 {
                    f.fill(0, h - 120 * s, w, 120 * s, 0xFFFFFF)
                    f.fill(24 * s, h - 110 * s, s, 100 * s, 0xE0B040)
                    f.fill(60 * s, h - 110 * s, (40 + k * 7 % 500) * s, 100 * s, 0x990000)
                }
                _ = st.add(f.px)
            }
            let q = picture(st)
            check("固定横幅的边框不会变成贯穿全图的细线", st.rows == 3000 * s && same(q, p, 0, 2880 * s))
        }
        // Titles and panes that scroll along for a while before they stick.
        for up in [false, true] {
            let all = page(700, 3000, s)
            all.fill(0, 0, w, 110 * s, 0xDDE4EE); all.fill(20 * s, 80 * s, 300 * s, 12 * s, 0x334455)             // a banner, then the title
            for i in 0..<12 { all.fill(12 * s, (140 + i * 30) * s, (40 + i * 5 % 37) * s, 10 * s, 0x445566) }        // the pane
            st = Stitcher(width: w, height: h, scale: s); lost = false
            for k in Array(stride(from: 0, to: 2400, by: 45)) + [2400] {
                let y = (up ? 2400 - k : k) * s, f = frame(all, h, y, s), stick = min(y, 70 * s)
                if y > stick {
                    f.fill(0, 0, 118 * s, h, 0xFFFFFF)
                    f.paste(all, y: 70 * s, rows: 40 * s)
                    for r in (40 * s)..<(480 * s) { memcpy(f.px.p + r * w, all.px.p + (r + 70 * s) * w, 118 * s * 4) }
                }
                if st.add(f.px) == .lost { lost = true }
            }
            _ = st.settle()
            let got = picture(st)
            var wrong = 0
            if got.h == all.h { for y in (110 * s)..<got.h { for x in (118 * s)..<w where got[x, y] != all[x, y] { wrong += 1 } } }
            check("标题和侧栏先滚动后固定，向\(up ? "上" : "下")：正文不缺不重", !lost && st.rows == 3000 * s && wrong == 0)
            check("顶部与页面顶部一致", got.h == all.h && same(got, all, 0, 110 * s))
        }
        // Pictures that finish loading while the page scrolls: a large part of the window suddenly looks different.
        for (name, share, photo) in [("色块", 0.6, false), ("照片", 0.6, true), ("整行照片", 1.0, true)] {
            let done = page(700, 3000, s), bare = page(700, 3000, s)
            var rng = Rng(v: 11)
            let places = [500, 1150, 1900, 2500].map { $0 * s }, high = 280 * s, wide = Int(Double(w) * share)
            for y in places {
                bare.fill(20 * s, y, wide - 40 * s, high, 0xEEEEEE)
                for r in y..<(y + high) { for x in (20 * s)..<(wide - 20 * s) {
                    done.px.p[r * w + x] = 0xFF000000 | (photo ? UInt32(rng.next(1 << 24)) : UInt32(60 + x * 100 / w) * 0x010101)
                } }
            }
            for up in [false, true] {
                st = Stitcher(width: w, height: h, scale: s); lost = false
                for k in stride(from: 0, through: 2400, by: 40) {
                    // Each picture appears once it is well inside the window.
                    let y = (up ? 2400 - k : k) * s, f = frame(done, h, y, s)
                    for q in places where up ? q < y + 60 * s : q + high > y + h - 60 * s {
                        for r in max(0, q - y)..<max(max(0, q - y), min(h, q + high - y)) { memcpy(f.px.p + r * w, bare.px.p + (y + r) * w, w * 4) }
                    }
                    if st.add(f.px) == .lost { lost = true }
                }
                if lost { print("        断开，\(st.rows) 行") }
                check("滚动途中加载出\(name)，向\(up ? "上" : "下")：不断开", !lost && st.rows == 3000 * s && same(picture(st), done, 0, 3000 * s))
            }
        }

        st = Stitcher(width: w, height: h, scale: s)
        _ = st.add(frame(p, h, 0, s).px)
        check("跳过一整屏会报告", st.add(frame(p, h, 1500 * s, s).px) == .lost && st.rows == h)
        check("往回滚能接上", st.add(frame(p, h, 200 * s, s).px) == .added && st.rows == 800 * s)

        let tall = page(300, 17000, s)
        st = Stitcher(width: tall.w, height: h, scale: s)
        var y = 0, full = false
        while y + h <= tall.h && !full { full = st.add(frame(tall, h, y, s).px) == .full; y += 400 * s }
        check("长度上限 30000 行", s == 1 ? !full : full && st.rows <= Stitcher.maxRows && st.rows > Stitcher.maxRows - 400 * s)
    } }

    if runs("up") { for s in [1, 2] {
        print("向上滚，\(s) 倍屏")
        let w = 700 * s, h = 600 * s, p = page(700, 3000, s), tw = 210
        for chrome in [false, true] {
            let st = Stitcher(width: w, height: h, scale: s), live = Thumb(width: tw)
            var lost = false
            for (n, y) in [1200, 1100, 960, 960, 800, 900, 1150, 1300, 1450, 1600, 1500, 1300, 1050, 830, 700, 560, 400, 230, 100, 0, 60, 0].enumerated() {
                if st.add(frame(p, h, y * s, s, chrome: chrome).px) == .lost { lost = true }
                if n % 3 != 1 { live.update(st) }
            }
            live.update(st)
            let what = chrome ? "有固定标题和底栏" : "来回滚", r = picture(st)
            check("\(what)：\(st.rows) 行", !lost && st.rows == 2200 * s && st.above == 1200 * s)
            check("\(what)：逐像素相同", same(r, p, chrome ? 50 * s : 0, (chrome ? 2160 : 2200) * s, skipRight: chrome ? 24 * s : 0))
            if chrome { check("标题在顶，底栏在底，各一次", r[300, 10] == steel && r[300, r.h - 10] == slate) }
            let fresh = Thumb(width: tw)
            fresh.update(st)
            let equal = fresh.read { a, n, _ in live.read { b, m, _ in n == m && memcmp(a, b, n * tw * 4) == 0 } }
            check("\(what)：逐步更新的预览与一次性生成的相同", equal)
            check("预览停在当前位置", live.read { _, _, f in abs(f - 90) < 3 })
        }
        print("原地变化，\(s) 倍屏")
        func busy(_ tick: Int) -> Picture {
            let f = frame(p, h, 0, s)
            var r = Rng(v: UInt64(tick + 1))
            for y in (200 * s)..<(300 * s) { for x in (500 * s)..<(640 * s) { f.px.p[y * w + x] = 0xFF000000 | UInt32(r.next(256)) * 0x010101 } }
            return f
        }
        let st = Stitcher(width: w, height: h, scale: s)
        var lost = 0
        _ = st.add(frame(p, h, 0, s).px)
        for i in 0..<60 where st.add(busy(i).px) == .lost { lost += 1 }
        check("静止页面上的动画不报“滚得太快”：60 帧误报 \(lost) 次", lost == 0 && st.rows == h)
        for i in 0..<20 {
            let f = busy(100 + i)
            f.fill(20 * s, 40 * s, (10 + i % 5) * s, 10 * s, 0xAA3300); f.fill(20 * s, h - 20 * s, (100 + i * 20) * s, 16 * s, 0x333333)
            if st.add(f.px) == .lost { lost += 1 }
        }
        check("相距很远的几处小变化也不误报", lost == 0 && st.rows == h)
        _ = st.add(frame(p, h, 0, s).px)
        for y in stride(from: 100, through: 2400, by: 100) where st.add(frame(p, h, y * s, s).px) == .lost { lost += 1 }
        check("之后继续滚也正常", lost == 0 && st.rows == 3000 * s && same(picture(st), p, 0, 3000 * s))
        check("真正跳过时仍然报告", st.add(frame(p, h, 900 * s, s).px) == .lost)
    } }

    if runs("panes") { for s in [1, 2] {
        print("带侧栏的程序窗口，\(s) 倍屏")
        // Like Claude or a mail program: fixed title, side panes, input box; only the middle scrolls.
        let W = 1100, H = 800, L = 220, R = 860, p = page(R - L, 3000, s)
        func app(_ y: Int, _ tick: Int) -> Picture {
            let f = Picture(W * s, H * s) { g in
                g.scaleBy(x: CGFloat(s), y: CGFloat(s))
                g.setFillColor(CGColor(gray: 249.0 / 255, alpha: 1)); g.fill(CGRect(x: 0, y: 0, width: L, height: H))
                g.setFillColor(Theme.rgb(211, 211, 211)); g.fill([CGRect(x: L - 1, y: 0, width: 1, height: H), CGRect(x: R, y: 0, width: 1, height: H)])
                if tick % 3 == 1 { g.setFillColor(Theme.rgb(220, 220, 220)); g.fill(CGRect(x: 8, y: 82, width: 190, height: 28)) }        // hover highlight
                for i in 0..<9 { text("＋ 左侧条目 \(i)", 14, 50 + i * 34, 15) }
                for i in 0..<7 { text("环境 \(i)", R + 16, 50 + i * 40, 15) }
                text("账户", 14, H - 34, 15)
                g.setFillColor(tick % 2 == 0 ? Theme.rgb(135, 206, 235) : Theme.rgb(211, 211, 211))
                g.fillEllipse(in: CGRect(x: 180, y: H - 32, width: 14, height: 14))                                                         // spinner
                g.setStrokeColor(Theme.rgb(128, 128, 128)); g.stroke(CGRect(x: CGFloat(L) + 20.5, y: CGFloat(H) - 69.5, width: CGFloat(R - L - 40), height: 44))
                text("输入框", L + 36, H - 58, 15, .gray)
            }
            f.paste(p, y: y * s, atX: L * s, atY: 40 * s, rows: (H - 120) * s)
            f.fill(R * s, 0, s, H * s, 0xD3D3D3)
            return f
        }
        func light(_ c: UInt32) -> Double {
            let red = Int(c >> 16 & 255), green = Int(c >> 8 & 255), blue = Int(c & 255)
            return Double(max(red, green, blue) + min(red, green, blue)) / 510
        }
        for (name, from, steps) in [("向下", 0, [0, 90, 60, 100, 120, 40, 100, 100, 150, 200, -120, 60, 60, 100, 180, 160, 200]),
                                    ("向上", 1500, [0, -90, -60, -100, -120, -40, -100, -150, -200, 120, -60, -60, -100, -180, -160, -200])] {
            let st = Stitcher(width: W * s, height: H * s, scale: s)
            var y = from, lost = false
            for (n, d) in steps.enumerated() { y += d; if st.add(app(y, n).px) == .lost { lost = true } }
            let grown = abs(y - from), start = min(y, from)
            check("\(name)：\(st.rows) 行", !lost && st.rows == (H + grown) * s)
            let r = picture(st)
            save(r, "long-panes-\(name == "向下" ? "down" : "up")-\(s)x.png")
            var wrong = 0
            for py in 0..<((grown + H - 120) * s) { for x in 0..<((R - L) * s) where r[L * s + x, py + 40 * s] != p[x, start * s + py] { wrong += 1 } }
            check("\(name)：中间逐像素相同，不同 \(wrong)", wrong == 0)
            var ink = 0, account = 0
            for py in (400 * s)..<r.h {
                let tail = py >= r.h - 40 * s
                for x in 0..<((L - 1) * s) where light(r[x, py]) < (tail ? 0.6 : 0.95) { if tail { account += 1 } else { ink += 1 } }
                for x in ((R + 1) * s)..<(W * s) where light(r[x, py]) < 0.95 { ink += 1 }
            }
            check("\(name)：侧栏条目只出现一次，账户栏在最底下", ink == 0 && account > 20)
        }
    } }

    if runs("bounce") { for s in [1, 2] {
        print("回弹滚动，\(s) 倍屏")
        let h = 600 * s, p = page(700, 1500, s), end = p.h - h
        let out = [40, 75, 96, 104, 100, 84, 61, 38, 20, 9, 3, 0]            // how far past the end, frame by frame
        for (name, chrome, along) in [("普通页面", false, false), ("标题和底栏不动", true, false), ("标题和底栏跟着动", true, true)] {
            for down in [true, false] {
                let st = Stitcher(width: p.w, height: h, scale: s), live = Thumb(width: 200)
                var lost = 0, y = down ? end - 500 * s : 500 * s
                func feed(_ y: Int, _ over: Int = 0) {
                    if st.add(frame(p, h, y + over, s, chrome: chrome, moving: along ? over : 0).px) == .lost { lost += 1 }
                    live.update(st)
                }
                feed(y)
                while y != (down ? end : 0) { y += (down ? 100 : -100) * s; feed(y) }
                for o in out { feed(y, (down ? o : -o) * s) }
                let longer = st.rows
                let cut = st.settle()
                live.update(st)
                let what = "\(name)，\(down ? "底部" : "顶部")", r = picture(st), first = down ? end - 500 * s : 0
                check("\(what)：空白裁掉，\(longer) → \(st.rows) 行", lost == 0 && cut && longer > st.rows && st.rows == h + 500 * s)
                check("\(what)：逐像素相同", same(r, p, chrome ? 50 * s : 0, st.rows - (chrome ? 40 * s : 0), shift: first, skipRight: chrome ? 24 * s : 0))
                if chrome { check("\(what)：标题和底栏各一次", r[300, 10] == steel && r[300, r.h - 10] == slate) }
                let fresh = Thumb(width: 200)
                fresh.update(st)
                check("\(what)：预览也跟着裁短", fresh.read { a, n, _ in live.read { b, m, _ in n == m && memcmp(a, b, n * 800) == 0 } })
            }
        }
        // A second bounce right after the first, with a title that gets a shadow once the page has moved.
        do {
            let st = Stitcher(width: p.w, height: h, scale: s)
            var lost = 0
            func feed(_ y: Int, _ over: Int = 0) {
                let f = frame(p, h, y + over, s, chrome: true, moving: over)
                if y > 0 && over < 48 * s { f.fill(0, 48 * s - over, f.w, 2 * s, 0x203040) }
                if st.add(f.px) == .lost { lost += 1 }
            }
            for y in stride(from: 0, through: end, by: 100 * s) { feed(y) }
            for o in out { feed(end, o * s) }
            _ = st.settle()
            for o in out { feed(end, o * s) }
            _ = st.settle()
            check("标题会变阴影、连续回弹两次", lost == 0 && st.rows == p.h && same(picture(st), p, 50 * s, p.h - 40 * s, skipRight: 24 * s))
        }
        // The empty end of a page that was really looked at stays.
        let st = Stitcher(width: p.w, height: h, scale: s)
        for y in stride(from: 0, through: end, by: 100 * s) { _ = st.add(frame(p, h, y, s).px) }
        _ = st.settle()
        for y in [end - 30 * s, end - 50 * s] { _ = st.add(frame(p, h, y, s).px) }
        check("页面自己的空白页边不会被误裁", !st.settle() && st.rows == p.h && same(picture(st), p, 0, p.h))
        // Nor is anything that has content.
        let up = Stitcher(width: p.w, height: h, scale: s)
        for y in [0, 200, 400, 300, 100] { _ = up.add(frame(p, h, y * s, s).px) }
        check("往回滚时已有的内容不会被裁", !up.settle() && up.rows == h + 400 * s && same(picture(up), p, 0, up.rows))
    } }

    if runs("fuzz") {
        print("随机滚动")
        // Touch pad: any distance from one pixel to most of the window, changing direction, coming to rest now and then.
        for s in [1, 2] {
            let h = 500 * s, p = page(600, 2500, s), limit = h - max(24 * s, h / 8) - 60 * s
            var bad = 0, frames = 0
            for run in 0..<16 {
                var r = Rng(v: UInt64(run * 7919 + s)), y = r.next(p.h - h), low = 0, high = 0, speed = 0, start = -1
                let chrome = run % 2 == 1, st = Stitcher(width: p.w, height: h, scale: s)
                low = y; high = y
                for _ in 0..<120 {
                    speed += r.next(161 * s) - 80 * s
                    let limit = chrome ? limit - 90 * s : limit
                    speed = max(-limit, min(limit, speed))
                    let to = max(0, min(p.h - h, y + speed))
                    if to == 0 || to == p.h - h { speed = 0 }
                    y = to
                    frames += 1
                    if start < 0 { start = y; low = y; high = y }
                    if st.add(frame(p, h, y, s, chrome: chrome).px) == .lost { bad += 1; print("        第 \(run) 轮在 \(y) 断开"); break }
                    low = min(low, y); high = max(high, y)
                    if r.next(10) == 0 { _ = st.settle() }
                }
                // Turning round without a rest may cost empty rows at an end, as they cannot be told from a bounce. Nothing else may be missing.
                let from = start - st.above, to = from + st.rows, title = chrome ? 50 * s : 0, foot = chrome ? 40 * s : 0
                func empty(_ a: Int, _ b: Int) -> Bool { a >= b || (a..<b).allSatisfy { y in (0..<p.w).allSatisfy { p[$0, y] == 0xFFFFFF } } }
                let ok = from >= low && to <= high + h && empty(low + title, from + title) && empty(to - foot, high + h - foot)
                    && same(picture(st), p, title, st.rows - foot, shift: from, skipRight: chrome ? 24 * s : 0)
                if !ok { bad += 1; print("        第 \(run) 轮：\(st.rows) 行，应为 \(high - low + h)") }
            }
            check("\(s) 倍屏：16 轮共 \(frames) 帧，出错 \(bad)", bad == 0)
        }
    }

    if runs("chat") {
        // The Claude window: side panes, an input box over the page with the text fading out above it, a ring that turns in the
        // bottom left corner, and a round button that floats above the box unless the page is at its end.
        for s in [1, 2] {
            print("聊天窗口，大步滚动，\(s) 倍屏")
            let W = 1000, H = 700, L = 180, R = 800, boxTop = H - 96, p = page(R - L, 5000, s), end = 5000 - H
            func chat(_ y: Int, _ tick: Int) -> Picture {
                let f = Picture(W * s, H * s) { g in
                    g.scaleBy(x: CGFloat(s), y: CGFloat(s))
                    g.setFillColor(CGColor(gray: 249.0 / 255, alpha: 1)); g.fill(CGRect(x: 0, y: 0, width: L, height: H))
                    for i in 0..<9 { text("左侧条目 \(i)", 14, 50 + i * 34, 14) }
                    for i in 0..<6 { text("环境 \(i)", R + 16, 50 + i * 40, 14) }
                    text("账户", 40, H - 30, 14)
                }
                for r in 0..<f.h { for x in 0..<(L * s) where f.px.p[r * f.w + x] & 255 == 249 {        // a tint that changes down the pane
                    let v = UInt32(249 - r * 8 / f.h - (x + r) / (40 * s) % 2); f.px.p[r * f.w + x] = 0xFF000000 | v * 0x010101
                } }
                f.paste(p, y: y, atX: L * s, atY: 0)
                f.fill(L * s, 0, (R - L) * s, 40 * s, 0xFFFFFF); f.fill(L * s, 39 * s, (R - L) * s, s, 0xDDDDDD)
                for r in ((boxTop - 30) * s)..<(boxTop * s) {                               // fading out
                    let k = UInt32((r - (boxTop - 30) * s) * 255 / (30 * s))
                    for x in (L * s)..<(R * s) { let v = f.px.p[r * f.w + x] & 255; f.px.p[r * f.w + x] = 0xFF000000 | (v + (255 - v) * k / 255) * 0x010101 }
                }
                f.fill(L * s, boxTop * s, (R - L) * s, 96 * s, 0xFFFFFF - UInt32(tick % 3) * 0x010101)       // slightly translucent
                f.fill((L + 20) * s, (boxTop + 4) * s, (R - L - 40) * s, 50 * s, 0xCCCCCC); f.fill((L + 21) * s, (boxTop + 5) * s, (R - L - 42) * s, 48 * s, 0xFFFFFF)
                f.fill((L + 40) * s, (boxTop + 24) * s, 90 * s, 9 * s, 0x777777); f.fill((L + 30) * s, (boxTop + 70) * s, 120 * s, 10 * s, 0x444444)
                f.fill((R - 90) * s, (boxTop + 70) * s, 50 * s, 10 * s, 0x1677FF)
                f.fill((14 + tick % 4 * 3) * s, (H - 28) * s, 8 * s, 16 * s, 0x1677FF)       // the ring
                f.fill((L + 20) * s, (boxTop + 10) * s, 3 * s, 38 * s, tick % 2 == 0 ? 0xBBBBBB : 0xC4C4C4)      // the side of the box, never quite the same
                f.fill((R - 8) * s, (20 + y / s * (H - 120) / 5000) * s, 6 * s, 80 * s, 0x999999)                 // the scroll bar, beside the right pane
                if y < end * s - 40 * s { f.fill((L + 290) * s, (boxTop - 40) * s, 34 * s, 34 * s, 0x888888); f.fill((L + 292) * s, (boxTop - 38) * s, 30 * s, 30 * s, 0xFFFFFF) }
                return f
            }
            func check(_ name: String, _ ys: [Int]) {
                let st = Stitcher(width: W * s, height: H * s, scale: s), live = Thumb(width: 200)
                var lost = 0
                for (n, y) in ys.enumerated() { if st.add(chat(y * s, n).px) == .lost { lost += 1 }; if n % 3 == 0 { live.update(st) } }
                _ = st.settle()
                live.update(st)
                let q = picture(st), low = ys.min()!, high = ys.max()!
                var wrong = 0, at = -1
                // Between the title at the top and the box, fade and button at the very end.
                if q.h == (high - low + H) * s {
                    for y in (40 * s)..<(q.h - 140 * s) { for x in ((L + 2) * s)..<((R - 10) * s) where q[x, y] != p[x - L * s, low * s + y] { wrong += 1; if at < 0 { at = y } } }
                }
                if wrong > 0 { save(q, "chat-\(s)x.png") }
                let boxes = (0..<q.h).filter { q[(R - 60) * s, $0] == 0x1677FF }.count
                let fresh = Thumb(width: 200)
                fresh.update(st)
                let equal = fresh.read { a, n, _ in live.read { b, m, _ in n == m && memcmp(a, b, n * 800) == 0 } }
                verify("\(name)：输入框只有一个，正文不缺不重", lost == 0 && q.h == (high - low + H) * s && wrong == 0 && boxes == 10 * s)
                if wrong > 0 {
                    var bands: [ClosedRange<Int>] = []
                    for y in 0..<(q.h - 140 * s) where y >= 40 * s && ((L + 2) * s..<(R - 10) * s).contains(where: { q[$0, y] != p[$0 - L * s, low * s + y] }) {
                        if let l = bands.last, y - l.upperBound < 8 { bands[bands.count - 1] = l.lowerBound...y } else { bands.append(y...y) }
                    }
                    print("        位置 \(ys.map { $0 - low }) 错在 \(bands.map { "\($0.lowerBound / s)-\($0.upperBound / s)" })")
                }
                if wrong > 0 || lost > 0 { print("        丢失 \(lost)，\(q.h) 行，不同 \(wrong)，从 \(at) 起，输入框 \(boxes / (10 * s)) 个") }
                verify("\(name)：预览一致", equal)
                // Dark pixels left of the pages where the account is written: only in the last rows.
                let account = (380 * s..<q.h).filter { y in (40 * s..<66 * s).contains { q[$0, y] & 255 < 100 } }
                verify("\(name)：账户栏在最底下", !account.isEmpty && account.allSatisfy { $0 > q.h - 40 * s })
            }
            check("一上来就大步向下", [0, 380, 760, 1140, 1150, 1500, 1880])
            check("大步向上", [end, end - 330, end - 660, end - 990, end - 1000, end - 1330])
            check("忽大忽小", [600, 930, 935, 950, 1280, 1230, 930, 600, 270, 0, 330, 660, 990, 1320, 1330])
            check("冲到底再停稳", [end - 800, end - 430, end - 60, end - 20, end - 6, end])
            var r = Rng(v: 77)
            for run in 0..<6 {
                var ys = [r.next(end)]
                for _ in 0..<40 { ys.append(max(0, min(end, ys.last! + r.next(600) - 300))) }
                check("随机第 \(run + 1) 轮", ys)
            }
        }
    }

    if runs("speed") {
        print("拼接速度")
        for (w, h, s) in [(2560, 1440, 1), (1470, 956, 2)] {
            let p = page(w, h + 1500 / s, s), fs = stride(from: 0, through: 1500, by: 60).map { frame(p, h * s, $0, s) }
            let st = Stitcher(width: w * s, height: h * s, scale: s), live = Thumb(width: 384)
            _ = st.add(fs[0].px); _ = st.add(fs[1].px); live.update(st)
            var join = Duration.zero, preview = Duration.zero, ok = true
            for f in fs.dropFirst(2) {
                let a = ContinuousClock.now
                ok = st.add(f.px) == .added && ok
                let b = ContinuousClock.now
                live.update(st)
                join += b - a; preview += ContinuousClock.now - b
            }
            let n = Double(fs.count - 2), j = join / .milliseconds(1) / n, v = preview / .milliseconds(1) / n
            let a = ContinuousClock.now
            _ = st.result(space: space)
            check(String(format: "%d × %d：拼一帧 %.1f 毫秒，预览 %.1f 毫秒，输出 %.0f 毫秒", w * s, h * s, j, v, (ContinuousClock.now - a) / .milliseconds(1)),
                  ok && st.rows == h * s + 1500 && j < 16)
        }
    }
}

private func verify(_ name: String, _ ok: Bool) { check(name, ok) }
