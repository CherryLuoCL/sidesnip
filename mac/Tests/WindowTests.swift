import AppKit

/// The long screenshot tests of the Windows version, with the same windows drawn here: things that float over the page, a chat window
/// with side panes and a list under the pointer, and a list of chats that fills the height of the window.

private func dist(_ a: UInt32, _ b: UInt32) -> Int { abs(Int(a >> 8 & 255) - Int(b >> 8 & 255)) }

private func floating(_ s: Int) {
    let w = 700 * s, h = 600 * s, p = page(700, 3000, s)
    func chat(_ q: Picture, _ y: Int, _ caret: Bool, _ label: Bool) -> Picture {
        let f = frame(q, h, y * s, s)
        func fill(_ x: Int, _ y: Int, _ a: Int, _ b: Int, _ c: UInt32) { f.fill(x * s, y * s, a * s, b * s, c) }
        fill(0, 0, 700, 40, 0x4682B4); fill(0, 520, 700, 80, 0xFFFFFF); fill(20, 525, 660, 3, 0x00FF00); fill(20, 580, 660, 3, 0x00FF00)
        if caret { fill(40, 540, 2, 20, 0) }
        fill(334, 470, 32, 32, 0xFF00FF)
        if label { fill(300, 55, 100, 24, 0xFFA500) }
        return f
    }
    for (name, way) in [("向下", [300, 18]), ("向上", [2300, -18]), ("先下后上", [1200, 6, -18]), ("先上后下", [1200, -6, 18])] { for label in [false, true] {
        let st = Stitcher(width: w, height: h, scale: s)
        var y = way[0], lo = y, hi = y, lost = 0, n = 0
        _ = st.add(chat(p, y, true, label).px)
        for d in way.dropFirst() { for _ in 0..<abs(d) {
            y += d.signum() * (25 + n * 37 % 110); lo = min(lo, y); hi = max(hi, y)
            if st.add(chat(p, y, n % 3 != 0, label).px) == .lost { lost += 1 }
            if n % 2 == 0, st.add(chat(p, y, n % 3 == 0, label).px) == .lost { lost += 1 }
            n += 1
        } }
        let r = picture(st), rows = (hi - lo + 600) * s
        var button = 0, box = 0, tag = 0, wrong = 0
        for q in 0..<r.h {
            let c = r[350 * s, q]; if c == 0xFF00FF { button += 1 }; if c == 0x00FF00 { box += 1 }; if c == 0xFFA500 { tag += 1 }
            if q < 80 * s || q >= r.h - 130 * s || r.h != rows { continue }
            for x in 0..<(676 * s) where r[x, q] != p[x, lo * s + q] { wrong += 1; break }
        }
        let ok = lost == 0 && r.h == rows && button == 32 * s && box == 6 * s && tag == (label ? 24 * s : 0) && wrong == 0
        check("\(name)\(label ? "，顶部有标签" : "")：浮动的东西各一份，正文完整（\(r.h)/\(rows) 行，按钮 \(button / s)，输入框 \(box / s)，标签 \(tag / s)，错 \(wrong)）", ok)
    } }
    let before = frame(p, p.h, 0, s); before.fill(450 * s, 1450 * s, 180 * s, 100 * s, 0xDCDCDC)
    for dy in [-60, -25, 25, 60] { for rest in [true, false] {
        let st = Stitcher(width: w, height: h, scale: s); var y = 1200 - 300 * dy.signum(), lost = 0; let start = y, steps = 300 / abs(dy)
        for i in 0..<steps { if st.add(chat(before, y, i % 2 == 0, false).px) == .lost { lost += 1 }; y += dy }
        if rest { _ = st.add(chat(before, y, true, false).px); _ = st.add(chat(p, y, true, false).px) }
        for i in 0..<(3 * steps) { if st.add(chat(p, y, i % 2 == 0, false).px) == .lost { lost += 1 }; y += dy }
        let low = min(start, y - dy), want = (abs(y - dy - start) + 600) * s, r = picture(st); var old = 0
        if r.h != want { old = -1 } else { for q in (1450 * s)..<(1550 * s) { for x in (450 * s)..<(630 * s) where r[x, q - low * s] != p[x, q] { old += 1 } } }
        check("图片晚加载，每步 \(dy)，\(rest ? "停着" : "滚动中")加载：没有旧画面留下（\(old)）", lost <= 1 && old == 0)
    } }
}

private let CW = 960, CH = 800, CL = 216, CR = 720, TL = 262, TR = 675, Head = 34, List = 2250, CP = 2600
private func chatText(_ s: Int, _ hover: Int) -> Picture {
    Picture((CR - CL) * s, CP * s) { g in
        var r = Rng(v: 7); let x = TL - CL; var y = 20, i = 0
        func box(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ v: Int) { g.setFillColor(Theme.rgb(v, v, v)); g.fill(CGRect(x: x * s, y: y * s, width: w * s, height: h * s)) }
        while y < List - 40 { text("第 \(i) 条 " + String(repeating: Array("重试截图拼接内容")[r.next(8)], count: 3 + r.next(18)) + " \(r.next(9999))", (x + (i % 3 == 0 ? 0 : 25)) * s, y * s, 13 * s); y += i % 5 == 0 ? 44 : 21; i += 1 }
        for (k, n) in ["正常 推荐", "还有重复或缺行", "还提示滚得太快", "先跑真实窗口测试"].enumerated() {
            let y = List + k * 40
            if k == hover { box(x + 2, y, TR - TL - 6, 38, 220); text("√", (TR - CL - 30) * s, (y + 10) * s, 13 * s, .gray) }
            box(x + 10, y + 8, 20, 20, 245); text(["A", "B", "C", "D"][k], (x + 13) * s, (y + 10) * s, 13 * s, .darkGray)
            text(n, (x + 38) * s, (y + 3) * s, 13 * s); text("先看你发来的长截图再告诉你\(k)", (x + 38) * s, (y + 19) * s, 13 * s, .gray)
        }
    }
}
private var chrome: [String: Picture] = [:]
private func chatFrame(_ t: [Picture], _ s: Int, _ y: Int, _ pointer: Int, _ tick: Int) -> Picture {
    let at = pointer - Head + y - List, hover = pointer > 0 && at >= 0 && at < 160 ? at / 40 : -1, key = "\(s)"
    if chrome[key] == nil { chrome[key] = Picture(CW * s, CH * s) { g in
        func box(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ v: Int) { g.setFillColor(Theme.rgb(v, v, v)); g.fill(CGRect(x: x * s, y: y * s, width: w * s, height: h * s)) }
        box(CL, Head - 1, CR - CL, 1, 220); text("鼠标侧键截图功能", 229 * s, 8 * s, 13 * s)
        text("输入 / 以使用命令", 253 * s, (CH - 92) * s, 13 * s, .gray); text("＋", 250 * s, (CH - 60) * s, 13 * s); text("无文件夹  本地", 252 * s, (CH - 24) * s, 13 * s)
        box(0, 0, CL, CH, 250); box(CL - 1, 0, 1, CH, 220); box(CR, 0, 1, CH, 220)
        for i in 0..<13 { text("左侧条目 \(i)", 14 * s, (10 + i * 30) * s, 13 * s) }
        for i in 0..<9 { text("环境 \(i)", (CR + 16) * s, (10 + i * 26) * s, 13 * s) }
        box(0, CH - 36, CL, 1, 220); text("账户", 30 * s, (CH - 26) * s, 13 * s)
    } }
    let c = chrome[key]!, f = Picture(CW * s, CH * s) { _ in }
    f.paste(c, y: 0)
    f.paste(t[hover + 1], y: y * s, atX: CL * s, atY: Head * s, rows: (CH - Head - 160) * s)
    func edge(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ v: UInt32) { f.fill(x * s, y * s, w * s, s, v); f.fill(x * s, (y + h) * s, w * s, s, v); f.fill(x * s, y * s, s, h * s, v); f.fill((x + w) * s, y * s, s, (h + 1) * s, v) }
    edge(239, CH - 155, 456, 125, tick < 9 ? 0xC0C0C0 : 0x808080)
    if tick > 11 { edge(250, CH - 145, 40, 45, tick % 7 == 0 ? 0x808080 : 0xC0C0C0) }
    if tick % 4 < 2 { f.fill(252 * s, (CH - 90) * s, s, 15 * s, 0) }
    f.fill(670 * s, (CH - 62) * s, 18 * s, 20 * s, 0xB22222)
    f.fill(190 * s, (CH - 26) * s, 12 * s, 12 * s, tick % 2 == 0 ? 0x87CEEB : 0xD3D3D3)
    f.fill(CR * s, 0, s, CH * s, 0xDCDCDC)
    return f
}
/// Wrong rows of the page, first wrong one, and things left beside it where nothing should be.
private func judge(_ r: Picture, _ t: Picture, _ s: Int, _ lo: Int, _ rows: Int, tick: Bool) -> (Int, Int, Int) {
    var wrong = 0, first = -1, left = 0
    if r.h == rows { for q in (Head * s)..<(rows - 170 * s) { for x in (CL * s)..<(CR * s) {
        let px = x / s, line = lo + q / s - Head, mark = tick && px >= TR - 34 && px < TR - 8 && line >= List
        if dist(r[x, q], t[x - CL * s, (lo - Head) * s + q]) > (mark ? 255 : px >= TL && px < TR ? 48 : 10) { wrong += 1; if first < 0 { first = q / s }; break }
    } } }
    for q in (420 * s)..<max(420 * s, r.h - 40 * s) { for x in 0..<r.w where (x < (CL - 1) * s || x > (CR + 1) * s) && r[x, q] >> 8 & 255 < 240 { left += 1; break } }
    return (wrong, first, left)
}
private func chatWindow(_ s: Int, _ steps: [Int]) {
    let t = (-1..<4).map { chatText(s, $0) }, end = CP - (CH - 34)
    for step in steps { for way in [[end, 500], [600, end], [1300, end, 500], [1300, 500, end]] { for mouse in [false, true] {
        let st = Stitcher(width: CW * s, height: CH * s, scale: s)
        var y = way[0], lo = y, hi = y, tick = 0, n = 0, lost = 0, off = 0, pointer = mouse ? 520 : -1; let start = y
        func show(_ p: Int) { pointer = p; if st.add(chatFrame(t, s, y, p, tick).px) == .lost { lost += 1 }; tick += 1; if st.top - st.above != (y - start) * s { off += 1 } }
        func rest() { if mouse && y == end { for p in [560, 600, 610, 590, 550, 510, 470, 430, 390, 350, 300] { show(p) } } }
        show(pointer); rest()
        for goal in way.dropFirst() {
            while y != goal { y += (goal - y).signum() * min(abs(goal - y), step + n * 29 % (step * 2)); n += 1; lo = min(lo, y); hi = max(hi, y); show(pointer); if n % 3 == 0 { show(pointer) } }
            rest()
        }
        let r = picture(st), rows = (hi - lo + CH) * s, (wrong, first, left) = judge(r, t[0], s, lo, rows, tick: true)
        let ok = r.h == rows && lost <= (step >= 160 ? 1 : 0) && off <= lost && wrong == 0 && left == 0
        check("\(way)，每步 \(step) 起\(mouse ? "，鼠标在列表上" : "")：\(r.h)/\(rows) 行，丢 \(lost)，错位 \(off)，错行 \(wrong)（从 \(first) 起），两侧残留 \(left)", ok)
    } } }
}
private func random(_ s: Int, _ from: Int, _ count: Int) {
    let t = (-1..<4).map { chatText(s, $0) }, end = CP - (CH - 34); var bad = 0
    for seed in from..<(from + count) {
        var r = Rng(v: UInt64(seed * 7919 + 11)); let fast = [30, 90, 180, 260][seed % 4], change = 3 + r.next(27)
        let st = Stitcher(width: CW * s, height: CH * s, scale: s)
        var y = r.next(3) == 0 ? end : 500 + r.next(end - 500), lo = y, hi = y, tick = r.next(12), lost = 0, n = 0, pointer = r.next(2) == 0 ? -1 : 60 + r.next(560)
        func show() {
            let f = chatFrame(t, s, y, pointer, tick); tick += 1
            if n > change { for i in 0..<f.px.count { let v = f.px.p[i] & 0xFFFFFF; if v != 0xFFFFFF && v != 0 { let o = UInt32(i / 97 % 7 == 0 ? 3 : 1), a = v >> 16, b = v >> 8 & 255, c = v & 255; f.px.p[i] = 0xFF000000 | (a > o ? a - o : 0) << 16 | (b > o ? b - o : 0) << 8 | (c > o ? c - o : 0) } } }
            n += 1; if st.add(f.px) == .lost { lost += 1 }
        }
        show()
        for _ in 0..<(1 + r.next(4)) {
            let goal = r.next(3) == 0 ? end : 300 + r.next(end - 300); var v = 2
            while y != goal { v = max(2, min(fast, v + r.next(fast / 3 + fast / 2) - fast / 3)); y += (goal - y).signum() * min(abs(goal - y), v); lo = min(lo, y); hi = max(hi, y); show(); if r.next(6) == 0 { show() } }
            for _ in 0..<r.next(5) { if pointer > 0 { pointer = max(60, min(620, pointer + r.next(120) - 60)) }; show() }
        }
        let q = picture(st), rows = (hi - lo + CH) * s, (wrong, first, left) = judge(q, t[0], s, lo, rows, tick: true), ok = q.h == rows && wrong == 0 && left == 0
        if !ok { bad += 1; print("        种子 \(seed)，最快 \(fast)：\(q.h)/\(rows) 行，丢 \(lost)，错行 \(wrong)（从 \(first) 起），两侧残留 \(left)") }
    }
    check("\(s) 倍屏，种子 \(from) 到 \(from + count - 1)：出错 \(bad)", bad == 0)
}
private func list(_ full: Bool, _ s: Int) {
    let w = 1000, h = 760, strip = 60, l = 310, head = 60, foot = full ? 210 : 170, tall = 3400, view = h - head - foot
    func c(_ v: UInt32) -> CGColor { Theme.rgb(Int(v >> 16 & 255), Int(v >> 8 & 255), Int(v & 255)) }
    func col(_ r: inout Rng) -> UInt32 { UInt32(60 + r.next(170)) << 16 | UInt32(60 + r.next(170)) << 8 | UInt32(60 + r.next(170)) }
    let chat = Picture((w - l) * s, tall * s) { g in
        func box(_ x: Int, _ y: Int, _ a: Int, _ b: Int, _ v: UInt32) { g.setFillColor(c(v)); g.fill(CGRect(x: x * s, y: y * s, width: a * s, height: b * s)) }
        box(0, 0, w - l, tall, 0xEDEDED); var r = Rng(v: 3), y = 20, i = 0
        while y < tall - 90 {
            let me = r.next(3) == 0, n = 2 + r.next(22), bw = n * 14 + 40, bh = r.next(4) == 0 ? 64 : 40, x = me ? w - l - 76 - bw : 76
            box(me ? w - l - 64 : 24, y, 40, 40, col(&r)); box(x, y, bw, bh, me ? 0x90EE90 : 0xFFFFFF)
            text(String(repeating: Array("今天截图测试聊天记录内容")[r.next(12)], count: n) + "\(i)", (x + 10) * s, (y + 10) * s, 14 * s); y += bh + 24; i += 1
        }
    }
    let base = Picture(w * s, h * s) { g in
        func box(_ x: Int, _ y: Int, _ a: Int, _ b: Int, _ v: UInt32) { g.setFillColor(c(v)); g.fill(CGRect(x: x * s, y: y * s, width: a * s, height: b * s)) }
        box(0, 0, w, h, 0xEDEDED); box(l, head - 1, w - l, 1, 0xDCDCDC); box(l, h - foot, w - l, 1, 0xDCDCDC); text("群聊", (l + 24) * s, 20 * s, 14 * s); text("发送", (w - 80) * s, (h - 40) * s, 14 * s, .gray)
        box(strip, 0, l - strip, h, 0xF7F7F7); box(0, 0, strip, h, 0x2E2E2E); box(l - 1, 0, 1, h, 0xDCDCDC)
        for i in 0..<6 { box(18, 20 + i * 56, 24, 24, 0x696969) }; box(18, h - 50, 24, 24, 0x696969)
        if full { for q in 0..<h { box(0, q, 12, 1, UInt32(44 + q * 4 / h) << 16 | 46 << 8 | UInt32(46 + q * 3 / h)) } }
        box(l + 10, h - foot + 8, w - l - 16, 1, 0xA9A9A9); box(l + 10, h - 16, w - l - 16, 1, 0xA9A9A9); box(l + 10, h - foot + 8, 1, foot - 24, 0xA9A9A9)
        var r = Rng(v: 9); box(strip, h - 4, w - strip, 2, 0xA9A9A9)
        for i in 0..<(full ? 11 : 5) { let q = 60 + i * 64; if i == 3 { box(strip, q, l - strip, 64, 0xDCDCDC) }; box(strip + 12, q + 12, 40, 40, col(&r)); text("联系人\(i)", (strip + 62) * s, (q + 12) * s, 14 * s); text(String(repeating: "消", count: 4 + r.next(8)), (strip + 62) * s, (q + 36) * s, 14 * s, .gray) }
    }
    func shot(_ y: Int, _ tick: Int) -> Picture {
        let f = Picture(w * s, h * s) { _ in }; f.paste(base, y: 0); f.paste(chat, y: y * s, atX: l * s, atY: head * s, rows: view * s)
        if tick % 4 < 2 { f.fill((l + 24) * s, (h - 110) * s, s, 18 * s, 0) }
        f.fill((w - 9) * s, 0, 9 * s, h * s, 0xB0C4DE); f.fill((w - 30) * s, 0, 30 * s, 24 * s, 0xB22222)
        var q = 30; while q < h - 20 { f.fill((w - 9) * s, q * s, 9 * s, 20 * s, 0x4682B4); q += 90 }
        // The side of the input box, and what is outside the round lower corner of the window.
        f.fill((w - 6) * s, (h - foot + 8) * s, s, (foot - 24) * s, 0xA9A9A9)
        for r in 0..<(12 * s) { f.fill(0, h * s - 1 - r, max(1, Int(12 * Double(s) - (Double(r) * (24 * Double(s) - Double(r))).squareRoot())), 1, 0x555555) }
        return f
    }
    for seed in 0..<4 {
        var r = Rng(v: UInt64(seed + 1)), y = seed % 2 == 0 ? tall - view : 1400, n = 0; var lo = y, hi = y; let fast = [20, 60, 120, 200][seed], st = Stitcher(width: w * s, height: h * s, scale: s), first = shot(y, 0)
        var lost = 0; _ = st.add(first.px)
        for goal in seed % 2 == 0 ? [600] : [2300, 700] { while y != goal { y += (goal - y).signum() * min(abs(goal - y), 2 + r.next(fast)); lo = min(lo, y); hi = max(hi, y); n += 1; if st.add(shot(y, n).px) == .lost { lost += 1 } } }
        let b = picture(st), rows = (hi - lo + h) * s; var wrong = 0, torn = 0, stray = 0, side = 0; let whole = (full ? h - 8 : 420) * s
        if b.h == rows { for q in (head * s)..<(rows - (foot + 1) * s) { for x in stride(from: l * s, to: (w - 9) * s, by: 2) where dist(b[x, q], chat[x - l * s, (lo - head) * s + q]) > 10 { wrong += 1; break } } }
        for q in 0..<whole { for x in stride(from: q > (h - 16) * s ? 16 * s : 0, to: (l - 1) * s, by: 2) where b[x, q] != first[x, q] { torn += 1; break } }
        for q in whole..<(b.h - 4 * s) { for x in stride(from: (strip + 2) * s, to: (l - 2) * s, by: 2) where abs(Int(b[x, q] >> 16) - 247) > 2 { stray += 1; break } }
        for q in (h * 3 / 4 * s)..<max(h * 3 / 4 * s, rows - max(foot, h / 4) * s) where b.h == rows && b[(w - 4) * s, q] != 0xB0C4DE { side += 1 }
        // The side of the input box is whole, and the corner is at the bottom of the picture only.
        var box = 0, corner = 0
        for q in 0..<b.h { if b[(w - 6) * s, q] == 0xA9A9A9 { box += 1 }; if b[0, q] == 0x555555 { corner += q >= b.h - 12 * s ? 1 : 1000 } }
        check("\(full ? "满" : "短")列表不拆开，速度 \(fast)：\(b.h)/\(rows) 行，丢 \(lost)，错行 \(wrong)，拆开 \(torn)，多余 \(stray)，右边缘碎块 \(side)，输入框边线 \(box / s)，圆角 \(corner / s)", b.h == rows && wrong == 0 && torn == 0 && stray == 0 && side == 0 && box == (foot - 24) * s && corner == 12 * s)
    }
}
/// What the program takes at the moment, in MB.
private func footprint() -> Int {
    var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
    _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
    return Int(i.phys_footprint >> 20)
}

private func memory() {
    let w = 1470, h = 900, s = 2, tall = 12000, p = page(w, tall, s), before = footprint()
    var most = before, picture = 0
    autoreleasepool {
        let j = Joiner(width: w * s, height: h * s, scale: s, thumbWidth: 384)
        for y in stride(from: 0, through: tall - h, by: 60) {
            if let b = j.take() { memcpy(b.p, p.px.p + y * s * p.w, b.count * 4); j.offer(b) }
            usleep(8000); most = max(most, footprint())
        }
        let i = j.finish(space: space)
        most = max(most, footprint()); picture = (i?.height ?? 0) * w * s * 4 / 1_048_576
    }
    usleep(100_000)
    let after = footprint()
    check("长图本身 \(picture) MB，最多占 \(most - before) MB，截完剩 \(after - before) MB", picture > 200 && most - before < 600 && after - before < 60)
}

func windowTests() {
    for s in [1, 2] { if runs("float\(s)") { print("浮在页面上的东西，\(s) 倍屏"); floating(s) } }
    for s in [1, 2] { if runs("list\(s)") { print("微信那样的会话列表，\(s) 倍屏"); list(true, s); list(false, s) } }
    for (name, s, steps) in [("window1", 1, [20, 80, 160]), ("window2", 2, [8]), ("window3", 2, [20, 45]), ("window4", 2, [80, 120, 160])] where runs(name) {
        print("带侧栏、输入框和列表的聊天窗口，\(s) 倍屏"); chatWindow(s, steps)
    }
    for (name, s, from) in [("random1", 1, 100), ("random2", 2, 0), ("random3", 2, 12)] where runs(name) { print("聊天窗口里随机滚动"); random(s, from, s == 1 ? 24 : 12) }
    if runs("memory") { print("长截图的内存"); memory() }
}
