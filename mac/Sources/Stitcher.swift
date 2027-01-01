import CoreGraphics
import Foundation

/// Plain memory that belongs to one object. Arrays would check every access, which is too slow for whole frames.
final class Buffer<T> {
    let p: UnsafeMutablePointer<T>, count: Int
    init(_ n: Int, _ zero: T) { count = n; p = .allocate(capacity: max(1, n)); p.initialize(repeating: zero, count: max(1, n)) }
    /// Not cleared: for memory that is written before it is read.
    init(raw n: Int) { count = n; p = .allocate(capacity: max(1, n)) }
    deinit { p.deallocate() }
}
typealias Pixels = Buffer<UInt32>       // 0xAARRGGBB, rows from the top without gaps

/// Joins successive captures of one scrolling region into a tall image. Finds how far the content moved between two frames,
/// down or up, so the picture grows at either end. Parts that do not scroll (title, input box, side panes) appear once in the result.
/// Not thread-safe: one thread feeds it and reads from it.
final class Stitcher {
    enum Feed { case first, same, added, moved, lost, full }
    /// How the panes are shown: their upper part (cut rows) at the top, the rest at the very bottom, background between.
    struct Layout: Equatable { var left = 0, right = 0, cutL = 0, cutR = 0, version = 0 }

    static let maxRows = 30000
    private static let sums = 8, best = 16
    let W: Int, H: Int
    #if WEBTEST
    var trace: ((Stitcher, UnsafePointer<UInt32>, Int, Int, Int) -> Void)?
    var reference: UnsafePointer<UInt32> { UnsafePointer(last.p) }
    var sides: (Int, Int) { (lo, hi) }
    #endif
    private let s: Int                                       // pixels per point; sizes that belong to things on screen grow with it
    private let usable: Int
    private var acc: Pixels
    private var place: Buffer<Int32>                         // per row of acc: the row of the window it was taken from, how good that was
    private static let never: Int32 = -1, floated: Int32 = 1 << 20       //   depends on where title and foot are; floated: something was over it
    private var touched = (Int.max, Int.min)
    private var cover = (0, 0)                               // rows at the top and bottom that the last search took for title and foot
    private let last: Pixels, first: Pixels
    private var started = false
    private var rested = false
    private let still: Buffer<Int>, moved: Buffer<Int>, noise: Buffer<Int>  // per column: rows proving that it is fixed / that it scrolls / neither
    private let bg: Pixels, bgKnown: Buffer<Bool>
    private var lo = 0, hi: Int, lastShift = 0, span = 0
    private var room = 0                                     // spare rows in acc above the picture
    private(set) var top = 0                                 // where the last frame sits
    private(set) var rows = 0
    private(set) var above = 0                               // rows that were added above the first frame
    private var titles = Fixed(), feet = Fixed(), headMax = 0, footMax = 0  // rows at the top and bottom that do not scroll
    private let paneTop: Pixels, paneEnd: Pixels, paneVersion = Buffer(1, 0)     // panes as they were at the two ends of the picture
    private let ref: Pixels                                  // a frame from at least an eighth of the window ago
    private var refAt = 0                                    // where it sits, from the first frame's top
    private let rest: Pixels                                 // the frame when the page last came to rest
    private var restTop = 0, restEnd: Int                    // farthest places where the page came to rest, from the first frame's top

    init(width: Int, height: Int, scale: Int = 1) {
        W = width; H = height; s = max(1, scale)
        still = Buffer(W, 0); moved = Buffer(W, 0); noise = Buffer(W, 0)
        bg = Buffer(W, 0); bgKnown = Buffer(W, false)
        place = Buffer(H * 3, Self.never)
        acc = Pixels(raw: W * H * 3); last = Pixels(raw: W * H); first = Pixels(raw: W * H); rest = Pixels(raw: W * H)
        ref = Pixels(raw: W * H); paneTop = Pixels(raw: W * H); paneEnd = Pixels(raw: W * H)
        usable = W > 240 * s ? W - 24 * s : W                // leave a scroll bar at the right edge out of the comparison
        hi = usable
        restEnd = height
    }

    @inline(__always) private static func eq(_ a: UInt32, _ b: UInt32) -> Bool { (a ^ b) & 0xFFFFFF == 0 }
    /// Equal apart from a few shades: tinted panes and translucent boxes are never quite the same twice.
    @inline(__always) private static func near(_ a: UInt32, _ b: UInt32, _ by: Int32 = 5) -> Bool {
        let x = abs(Int32(a >> 16 & 255) &- Int32(b >> 16 & 255)), y = abs(Int32(a >> 8 & 255) &- Int32(b >> 8 & 255)), z = abs(Int32(a & 255) &- Int32(b & 255))
        return max(x, max(y, z)) <= by
    }
    @inline(__always) private static func lum(_ c: UInt32) -> Int32 {
        Int32(truncatingIfNeeded: ((c >> 16 & 255) &* 2 &+ (c >> 8 & 255) &* 5 &+ (c & 255)) >> 3)
    }

    /// Splits the rows among a few processor cores.
    static func bands(_ rows: Int, _ work: (Int, Int) -> Void) {
        let parts = min(6, ProcessInfo.processInfo.activeProcessorCount, rows / 64)
        if parts < 2 { work(0, rows); return }
        DispatchQueue.concurrentPerform(iterations: parts) { work(rows * $0 / parts, rows * ($0 + 1) / parts) }
    }

    private func copy(_ from: UnsafePointer<UInt32>, _ to: UnsafeMutablePointer<UInt32>, rows n: Int) {
        if n > 0 { memcpy(to, from, n * W * 4) }
    }

    /// Takes the buffer itself, so that the frame cannot be freed while it is being read.
    func add(_ frame: Pixels) -> Feed { withExtendedLifetime(frame) { add(frame.p) } }

    private func add(_ f: UnsafePointer<UInt32>) -> Feed {
        if !started {
            started = true
            copy(f, acc.p, rows: H); copy(f, last.p, rows: H); copy(f, first.p, rows: H); copy(f, rest.p, rows: H); copy(f, ref.p, rows: H); copy(f, paneTop.p, rows: H); copy(f, paneEnd.p, rows: H)
            rows = H
            for r in 0..<H { place.p[r] = Int32(r) }
            touch(0, H)
            return .first
        }
        var t = 0, e = H
        while t < H && sameRow(f, t) { t += 1 }
        if t == H { return .same }
        while e > t && sameRow(f, e - 1) { e -= 1 }

        let d = findShift(f, t, e)
        #if WEBTEST
        trace?(self, f, t, e, d)
        #endif
        if d == 0 { return inPlace(f, t, e) ? .same : .lost }       // lost: keep the old reference frame, so scrolling back recovers
        let up = max(0, -(top + d)), down = max(0, top + d + H - rows)
        if rows + up + down > Self.maxRows { return .full }
        top += d + up; lastShift = d
        vote(f, t, e, d, 1)
        // Something moving in a side pane (a spinner, say) hides that the rows beside it are a fixed title or foot.
        // Now that the panes are known, look again without them.
        var t2 = t, e2 = e
        while t2 < e2 && sameRow(f, t2) { t2 += 1 }
        while e2 > t2 && sameRow(f, e2 - 1) { e2 -= 1 }
        if e2 > t2 && (t2 != t || e2 != e) { vote(f, t, e, d, -1); t = t2; e = e2; vote(f, t, e, d, 1) }
        span = e - t
        let title = max(titles.usual, t), bottom = max(feet.usual, H - e)
        titles.note(t); feet.note(H - e)
        footMax = max(footMax, H - e); headMax = max(headMax, t)
        if up + down > 0 {
            reserve(up, down)
            rows += up + down; above += up
            for r in 0..<up { place.p[room + r] = Self.never }
            for r in (rows - down)..<rows { place.p[room + r] = Self.never }
            // Panes are shown at the two ends, so growing also changes what is shown a window's height from the old end.
            if down > 0 { touch(rows - down - H, rows) }
            if up > 0 { touch(0, up + H) }
        }
        store(f, max(title, cover.0), max(bottom, cover.1), d)
        copy(f, last.p, rows: H)
        return up + down > 0 ? .added : .moved
    }

    /// Takes over what this frame shows better than the picture does so far. Titles, input boxes and floating buttons are near the
    /// edges of the window, so every row is kept as it was when it was farthest from them; nobody has to know how tall they are,
    /// though it helps.
    private func store(_ f: UnsafePointer<UInt32>, _ title: Int, _ bottom: Int, _ d: Int) {
        let gone = top - above - refAt, far = abs(gone) >= H / 8, clear = H / 12     // since the older frame that is kept for comparison
        let W = W, H = H, acc = acc.p + (room + top) * W, place = place.p + room + top, ref = ref.p, last = last.p, lo = lo, hi = hi
        Self.bands(H) { x, y in
            for r in x..<y {
                let out = acc + r * W, new = f + r * W
                /// How far a row of the window is from title and foot.
                func depth(_ at: Int32) -> Int {
                    if at == Self.never { return Int.min }
                    let q = Int(at & (Self.floated - 1)), v = min(q - title, H - 1 - q - bottom)
                    return at >= Self.floated ? min(v, -1) : v
                }
                let before = depth(place[r])
                var at = Int32(r)
                if depth(at) > before && depth(at) >= 0 && min(r + d - title, H - 1 - r - d - bottom) >= clear {
                    // Outlines that stayed where they were although the page moved: something floats here. Any clean view is better.
                    // (Only told by comparison with a part of the old frame that was itself in the clear.)
                    let here = last + r * W, there = last + (r + d) * W
                    var marks = 0
                    for c in (lo + 1)..<max(lo + 1, hi) {
                        let v = new[c], u = new[c - 1], edge = abs(Int32(v >> 8 & 255) &- Int32(u >> 8 & 255)) > 20
                        marks &+= edge && v == here[c] && u == here[c - 1] && v != there[c] ? 1 : 0
                    }
                    if marks > 1 { at |= Self.floated }
                }
                if depth(at) > before {
                    memcpy(out, new, W * 4)
                    place[r] = at
                } else if far && min(r, r + gone) - title >= clear && H - 1 - max(r, r + gone) - bottom >= clear {
                    // Seen better before, but it may have changed since, as when a picture finished loading. Only what moved with the
                    // page is taken over, which leaves out whatever floats above it. Compared with a frame from a while ago, because
                    // over a short way the inside of a button looks as if it had moved, and well away from the edges, where text may fade out.
                    let old = ref + (r + gone) * W
                    for c in 0..<W { out[c] = Self.eq(new[c], old[c]) ? new[c] : out[c] }
                }
            }
        }
        touch(top, top + H)
        if far { copy(f, ref, rows: H); refAt = top - above }
    }

    /// Notes which rows of the picture may look different now, for the preview.
    private func touch(_ from: Int, _ to: Int) {
        touched = (min(touched.0, max(0, from) - above), max(touched.1, min(rows, to) - above))
    }
    /// Rows that changed since the last call, counted from the first frame's top; empty if none.
    func takeTouched() -> Range<Int> {
        defer { touched = (Int.max, Int.min) }
        return touched.0 < touched.1 ? touched.0..<touched.1 : 0..<0
    }

    /// Call when the page has come to rest. macOS lets a page run past its end and spring back; the empty strip that showed
    /// meanwhile is cut off again. Only cuts what is empty and never was at rest. Returns true if the picture changed.
    func settle() -> Bool {
        guard started else { return false }
        // What is fixed looks the same whenever the page rests, wherever that is.
        // (Not compared with the very first frame: many titles change once the page has moved.)
        if rested {
            titles.limit((0..<H).first { !same(rest.p + $0 * W, last.p + $0 * W) } ?? H)
            feet.limit((0..<H).first { !same(rest.p + (H - 1 - $0) * W, last.p + (H - 1 - $0) * W) } ?? H)
        }
        rested = true
        copy(last.p, rest.p, rows: H)
        let title = titles.usual, foot = feet.usual
        var cut = false
        let after = rows - (top + H)
        if after > 0 && top + H - above >= restEnd {
            // With a foot that stays put, the strip is above it; without one, or if it moved along, the strip is at the very end.
            let stays = (0..<foot).allSatisfy { same(acc.p + (room + rows - foot + $0) * W, last.p + (H - foot + $0) * W) }
            if stays && blank(from: rows - foot - after, to: rows - foot) || blank(from: rows - after, to: rows) {
                rows = top + H
                let t = max(title, min(H * 2 / 3, H - footMax))         // what is above that is there already
                copy(last.p + t * W, acc.p + (room + top + t) * W, rows: H - t)
                for r in t..<H { place.p[room + top + r] = Int32(r) }
                touch(0, rows)
                cut = true
            }
        }
        if top > 0 && top - above <= restTop {
            let stays = (0..<title).allSatisfy { same(acc.p + (room + $0) * W, last.p + $0 * W) }
            if stays && blank(from: title, to: title + top) || blank(from: 0, to: top) {
                room += top; rows -= top; above -= top; top = 0
                let n = min(H - foot, max(H / 3, headMax))
                copy(last.p, acc.p + room * W, rows: n)
                for r in 0..<n { place.p[room + r] = Int32(r) }
                touch(0, rows)
                cut = true
            }
        }
        restTop = min(restTop, top - above)
        restEnd = max(restEnd, top + H - above)
        // A title or pane that only sticks after a while looks different at the very top of a page. Show it as it is there.
        for (at, p) in [(top == 0, paneTop), (top + H == rows, paneEnd)] where at && rows > H && memcmp(p.p, last.p, W * H * 4) != 0 {
            copy(last.p, p.p, rows: H)
            paneVersion.p[0] += 1
            cut = true
        }
        return cut
    }

    /// Height of a fixed title or foot. A single pair of frames can be wrong either way, so it takes what several agree on.
    private struct Fixed {
        private var seen: [Int] = []
        var usual: Int { seen.count < 4 ? 0 : seen.min()! }
        /// A sudden drop is not believed until the page has come to rest.
        mutating func note(_ n: Int) {
            if n < usual { return }
            seen.append(n)
            if seen.count > 4 { seen.removeFirst() }
        }
        mutating func limit(_ n: Int) { seen = seen.map { min($0, n) } }
    }

    private func same(_ a: UnsafePointer<UInt32>, _ b: UnsafePointer<UInt32>) -> Bool {
        for c in lo..<hi where !Self.eq(a[c], b[c]) { return false }
        return true
    }

    /// Rows of the picture that have one colour each, apart from panes and scroll bar.
    private func blank(from: Int, to: Int) -> Bool {
        guard from >= 0, to <= rows, hi > lo else { return false }
        for r in from..<max(from, to) {
            let p = acc.p + (room + r) * W
            for c in lo..<hi where !Self.eq(p[c], p[lo]) { return false }
        }
        return true
    }

    /// Not scrolled, but something on the page changed: an animation, a picture that finished loading, a highlight.
    /// That covers clearly fewer rows than scrolling does, and there is content around it that stayed where it was.
    private func inPlace(_ f: UnsafePointer<UInt32>, _ t: Int, _ e: Int) -> Bool {
        let step = max(1, (hi - lo) / 220)
        var changed = 0, stayed = 0
        for r in 1..<H {
            if r >= t && r < e && !sameRow(f, r) { changed += 1; continue }
            for i in stride(from: r * W + lo, to: r * W + hi, by: step) where abs(Self.lum(f[i]) - Self.lum(f[i - W])) > 20 { stayed += 1; break }
        }
        if stayed < 12 * s { return false }
        // Small things that change far apart, say a dot at the top and a note at the bottom, are fine if more has stayed than changed.
        if (e - t) * 2 > (span > 0 ? span : H) && stayed < changed { return false }
        copy(f, last.p, rows: H)
        for r in t..<e {
            let i = room + top + r, q = Int(place.p[i] & (Self.floated - 1))
            if place.p[i] == Self.never || min(r - titles.usual, H - 1 - r - feet.usual) >= min(q - titles.usual, H - 1 - q - feet.usual) {
                copy(f + r * W, acc.p + i * W, rows: 1)
                place.p[i] = Int32(r)
            }
        }
        touch(top + t, top + e)
        return true
    }

    /// Makes space at one end. Takes some extra, so that not every frame copies the whole picture.
    private func reserve(_ up: Int, _ down: Int) {
        let have = acc.count / W
        var before = room, after = have - room - rows
        if up > before { before = min(Self.maxRows - rows, up + min(rows, 4000)) }
        if down > after { after = min(Self.maxRows - rows, down + min(rows, 4000)) }
        if before != room || after != have - room - rows {
            let n = Pixels(raw: (before + rows + after) * W)
            copy(acc.p + room * W, n.p + before * W, rows: rows)
            let m = Buffer(before + rows + after, Self.never)
            memcpy(m.p + before, place.p + room, rows * 4)
            acc = n; place = m; room = before
        }
        room -= up
    }

    private func sameRow(_ f: UnsafePointer<UInt32>, _ r: Int) -> Bool {
        let a = f + r * W, b = last.p + r * W
        var i = lo
        while i < hi {                                       // in pieces: the inner loop runs on many pixels at once
            let end = min(hi, i + 256)
            var other = 0
            for c in i..<end { other &+= Self.near(a[c], b[c]) ? 0 : 1 }
            if other > 0 { return false }
            i = end
        }
        return true
    }

    private func findShift(_ f: UnsafePointer<UInt32>, _ t: Int, _ e: Int) -> Int {
        cover = (0, 0)
        let m = e - t, limit = m - max(24 * s, m / 8), last = self.last.p
        if limit < 1 { return 0 }

        // Sample columns, and drop those that did not change at all.
        let step = max(1, (hi - lo) / 220), all = (hi - lo + step - 1) / step
        let diff = Buffer(all, 0)
        for r in stride(from: t, to: e, by: 2) {
            var p = r * W + lo
            for i in 0..<all { if !Self.eq(f[p], last[p]) { diff.p[i] += 1 }; p += step }
        }
        let cols = (0..<all).filter { diff.p[$0] > 0 }, n = cols.count
        if n < 4 { return 0 }

        let K = Self.sums
        let at = Buffer<Int>(raw: n), slot = Buffer<Int>(raw: n)
        for i in 0..<n { at.p[i] = lo + cols[i] * step; slot.p[i] = i * K / n }
        let a = Buffer<Int32>(raw: m * n), b = Buffer<Int32>(raw: m * n), fa = Buffer(m, SIMD8<Int32>()), fb = Buffer(m, SIMD8<Int32>())
        let still0 = Buffer(n, 0), lock = NSLock(), W = W
        Self.bands(m) { r0, r1 in
            let own = Buffer(n, 0)
            for r in r0..<r1 {
                let pf = f + (r + t) * W, pl = last + (r + t) * W, oa = a.p + r * n, ob = b.p + r * n
                var sa = SIMD8<Int32>(), sb = SIMD8<Int32>()
                for i in 0..<n {
                    let x = Self.lum(pf[at.p[i]]), y = Self.lum(pl[at.p[i]]), k = slot.p[i]
                    oa[i] = x; ob[i] = y
                    sa[k] &+= x; sb[k] &+= y
                    if abs(x - y) > 20 { own.p[i] += 1 }
                }
                fa.p[r] = sa; fb.p[r] = sb
            }
            lock.withLock { for i in 0..<n { still0.p[i] += own.p[i] } }
        }

        // Title and foot: from the edge of the window inwards as far as nothing has moved, up to the last row there with something on
        // it. They would speak for no shift at all. (A few columns may change, as when something turns in a pane beside them.)
        let state = Buffer<Int8>(m, 0)                       // 1: something that stayed, 2: moved
        Self.bands(m) { r0, r1 in
            for r in r0..<r1 {
                let p = a.p + r * n, q = b.p + r * n
                var moved = 0, marks = 0
                for i in 0..<n {
                    if abs(p[i] &- q[i]) > 2 { moved += 1 }
                    else if (i > 0 && abs(p[i] &- p[i - 1]) > 20) || (r > 0 && abs(p[i] &- p[i - n]) > 20 && abs(q[i] &- q[i - n]) > 20) { marks += 1 }
                }
                state.p[r] = moved * 16 > n ? 2 : marks > 1 ? 1 : 0
            }
        }
        var head = 0, foot = 0
        for r in 0..<(m / 3) { if state.p[r] == 2 { break }; if state.p[r] == 1 { head = r + 1 } }
        for r in 0..<(m / 3) { if state.p[m - 1 - r] == 2 { break }; if state.p[m - 1 - r] == 1 { foot = r + 1 } }
        cover = (head > 0 ? t + head : 0, foot > 0 ? H - e + foot : 0)
        let fixed = Buffer(m, false)
        for r in 0..<m where r < head || r >= m - foot { fixed.p[r] = true }

        // Coarse pass on row summaries, giving up on a shift as soon as it is worse than the best few.
        var cost = [Double](repeating: 0, count: Self.best), cand = [Int](repeating: 0, count: Self.best), have = 0
        // Scrolling hardly changes speed between two frames, so start at the last shift and go outwards from there.
        let skip = max(1, m / 350), reach = limit + abs(lastShift)
        for j in 0...(2 * reach) {
            let d = lastShift + (j + 1) / 2 * (j & 1 == 1 ? 1 : -1)
            if d == 0 || abs(d) > limit { continue }
            let r0 = max(0, -d), r1 = min(m, m - d), n0 = (r1 - r0 + skip - 1) / skip
            let worst = have < Self.best ? Double.greatestFiniteMagnitude : cost[Self.best - 1] * Double(n0)
            var sum = 0, r = r0, used = 0
            while r < r1 && Double(sum) < worst {
                if !fixed.p[r] && !fixed.p[r + d] {
                    let x = fa.p[r], y = fb.p[r + d]
                    sum += Int((pointwiseMax(x, y) &- pointwiseMin(x, y)).wrappedSum())
                    used += 1
                }
                r += skip
            }
            if Double(sum) >= worst || used * skip < 24 * s { continue }
            let c = Double(sum) / Double(used)
            if have == Self.best && c >= cost[Self.best - 1] { continue }
            var i = Self.best - 1
            if have < Self.best { i = have; have += 1 }
            while i > 0 && cost[i - 1] > c { cost[i] = cost[i - 1]; cand[i] = cand[i - 1]; i -= 1 }
            cost[i] = c; cand[i] = d
        }

        // Exact check. A column that fits better without any shift belongs to a side pane and has no say.
        var found = 0, foundRatio = Double.infinity, ratios: [(d: Int, ratio: Double)] = []
        let bad = Buffer<Int32>(raw: n), info = Buffer<Int32>(raw: n)
        for c in 0..<have {
            let d = cand[c], r0 = max(1, 1 - d), r1 = min(m, m - d)
            for i in 0..<n { bad.p[i] = 0; info.p[i] = 0 }
            for r in r0..<max(r0, r1) where !fixed.p[r] && !fixed.p[r + d] {
                let p = a.p + r * n, q = b.p + (r + d) * n
                let p1 = p - n, q1 = q - n, bp = bad.p, ip = info.p
                for i in 0..<n {
                    bp[i] &+= abs(p[i] &- q[i]) > 20 ? 1 : 0
                    ip[i] &+= max(abs(p[i] &- p1[i]), abs(q[i] &- q1[i])) > 20 ? 1 : 0
                }
            }
            var wrong = 0, seen = 0, total = 0
            for i in 0..<n {
                total += Int(info.p[i])
                if still0.p[i] * (r1 - r0) < Int(bad.p[i]) * m { continue }
                wrong += Int(bad.p[i]); seen += Int(info.p[i])
            }
            if seen < 60 || seen * 10 < total { continue }          // blank overlap proves nothing
            let ratio = Double(wrong) / Double(seen)
            ratios.append((d, ratio))
            if ratio < foundRatio { foundRatio = ratio; found = d }
            if ratio < 0.01 { break }
        }
        if foundRatio < 0.25 { return found }
        // Text that fades out and the blank inside of titles spoil the count when little overlaps. Then it has to stand out clearly.
        if foundRatio < 0.4 && !ratios.contains(where: { abs($0.d - found) > 2 && $0.ratio < 2 * foundRatio }) { return found }
        return elect(fa.p, fb.p, fixed.p, m, limit)
    }

    /// For when the window does not simply move as a whole: a picture finishes loading, or titles and panes scroll along for a bit
    /// before they stick. Each of the eight vertical strips finds its own shift: every row that is exactly the same somewhere in the
    /// old frame votes for one, and a clear majority wins. What sticks never goes farther than the page, so the farthest shift that
    /// neighbouring strips agree on is the page. If too much stays unexplained the answer is 0: better lost than joined wrongly.
    private func elect(_ new: UnsafePointer<SIMD8<Int32>>, _ old: UnsafePointer<SIMD8<Int32>>, _ fixed: UnsafePointer<Bool>, _ m: Int, _ limit: Int) -> Int {
        let K = Self.sums, need = 12 * s
        var won = [Int?](repeating: nil, count: K), unexplained = 0
        let votes = Buffer(2 * m + 1, 0)
        for k in 0..<K {
            for i in 0..<votes.count { votes.p[i] = 0 }
            var places: [Int32: [Int]] = [:], rows = 0                // rows: how much there was that has to be found again
            for r in 1..<m where !fixed[r] && old[r][k] != old[r - 1][k] { places[old[r][k], default: []].append(r); rows += 1 }
            for r in 1..<m where !fixed[r] && new[r][k] != new[r - 1][k] {
                // The row above has to agree as well; what is everywhere on the page proves nothing.
                guard let at = places[new[r][k]], at.count <= 8 else { continue }
                for q in at where old[q - 1][k] == new[r - 1][k] { votes.p[q - r + m] += 1 }
            }
            var best = 0, most = 0, next = 0
            for d in -limit...limit where votes.p[d + m] > most { most = votes.p[d + m]; best = d }
            for d in -limit...limit where abs(d - best) > 1 { next = max(next, votes.p[d + m]) }
            if most >= need && most >= 2 * next { won[k] = best } else if rows >= 4 * need { unexplained += 1 }
        }
        if unexplained > 1 { return 0 }
        var page = 0
        for k in 0..<K {
            guard let d = won[k], abs(d) > abs(page) else { continue }
            if (k > 0 && won[k - 1] == d) || (k + 1 < K && won[k + 1] == d) { page = d }
        }
        return page
    }

    // MARK: fixed side panes

    private func vote(_ f: UnsafePointer<UInt32>, _ t: Int, _ e: Int, _ d: Int, _ w: Int) {
        let from = max(t, t - d), n = min(e, e - d) - from, step = max(2, n / 300), W = W, last = last.p
        let still = still.p, moved = moved.p, noise = noise.p, low = H - H / 4      // what is fixed down there is rather a banner than a pane
        DispatchQueue.concurrentPerform(iterations: 1 + (W - 1) / 512) { part in      // by columns, so no two threads write the same counter
            let c0 = part * 512, c1 = min(W, c0 + 512)
            for r in stride(from: from, to: from + n, by: step) {
                let a = f + r * W, l = last + r * W, b = last + (r + d) * W
                for c in c0..<c1 {
                    let here = Self.near(a[c], l[c]), there = Self.near(a[c], b[c])
                    if here != there { if there { moved[c] += w } else if max(r, r + d) < low { still[c] += w } } else if !here && max(r, r + d) < low { noise[c] += w }
                }
            }
        }
        lo = pane(fromRight: false)
        hi = min(usable, W - pane(fromRight: true))
    }

    /// Width of the pane at one side that does not scroll; 0 if there is none.
    private func pane(fromRight: Bool) -> Int {
        var sum = 0, most = 0, width = 0
        for i in 0..<W {
            let c = fromRight ? W - 1 - i : i
            sum += still.p[c] - moved.p[c]
            if sum > most { most = sum; width = i + 1 }
        }
        if most < 200 * s || width * 10 >= W * 8 { return 0 }
        // The border of a fixed box, a column or two, does not make a pane.
        let firm = (0..<width).reduce(0) { let c = fromRight ? W - 1 - $1 : $1; return $0 + (still.p[c] > moved.p[c] ? 1 : 0) }
        if firm < 16 * s { return 0 }
        // Take in what flickers right beside it, up to the first column that really scrolls.
        var i = width
        while i * 10 < W * 8 {
            let c = fromRight ? W - 1 - i : i
            if moved.p[c] > still.p[c] + 2 * noise.p[c] { break }   // a highlight that vanishes looks like movement, one that appears like noise
            if noise.p[c] > 0 { width = i + 1 }
            i += 1
        }
        return width
    }

    func arrange() -> Layout {
        var l = Layout()
        l.version = paneVersion.p[0]
        if rows <= H { return l }
        l.left = pane(fromRight: false); l.right = pane(fromRight: true)
        if l.left + l.right >= W { return Layout(version: l.version) }
        if l.left + l.right == 0 { return l }
        // Rows at the bottom of the middle part that never changed, such as an input box.
        var foot = 0
        while foot < H / 2 {
            let a = first.p + (H - 1 - foot) * W, b = last.p + (H - 1 - foot) * W
            var other = 0
            for c in l.left..<(W - l.right) { other &+= Self.near(a[c], b[c]) ? 0 : 1 }
            if other * 32 > W - l.left - l.right { break }           // a scroll bar may have moved
            foot += 1
        }
        l.cutL = cut(0, l.left, H - foot)
        l.cutR = cut(W - l.right, W, H - foot)
        return l
    }

    private func cut(_ c0: Int, _ c1: Int, _ at: Int) -> Int {
        if c0 == c1 { return H }
        for c in c0..<c1 where !bgKnown.p[c] { bg.p[c] = mostCommon(c); bgKnown.p[c] = true }
        let empty = Buffer(H, false)
        for r in 0..<H {
            let p = first.p + r * W
            var other = 0
            for c in c0..<c1 { other &+= Self.near(p[c], bg.p[c], 16) ? 0 : 1 }
            empty.p[r] = other == 0
        }
        // A pane often has something at its very bottom, such as an account, with a gap above it: split at the end of the longest gap.
        var best = 0, end = 0, run = 0
        for r in (H / 3)..<H {
            if empty.p[r] { run += 1; continue }
            if run > best && r > H * 2 / 3 { best = run; end = r }
            run = 0
        }
        if best >= 40 * s { return end - 4 * s }
        var r = at
        while r > at - min(160 * s, at / 2) {                        // split between two entries, not through one
            if empty.p[r - 1] && (r >= H || empty.p[r]) { return r }
            r -= 1
        }
        return at
    }

    private func mostCommon(_ c: Int) -> UInt32 {
        var count: [UInt32: Int] = [:], best = 0, color: UInt32 = 0, r = 0
        while r < H {                                                // whole runs of one colour at a time
            let v = first.p[r * W + c]
            var end = r + 1
            while end < H && first.p[end * W + c] == v { end += 1 }
            let k = count[v, default: 0] + end - r
            count[v] = k
            if k > best { best = k; color = v }
            r = end
        }
        return color
    }

    /// One finished row of the result.
    func row(_ r: Int, into dst: UnsafeMutablePointer<UInt32>, _ l: Layout) {
        copy(acc.p + (room + r) * W, dst, rows: 1)
        func side(_ c0: Int, _ n: Int, _ cut: Int) {
            if n == 0 { return }
            let src = r < cut ? r : r >= rows - (H - cut) ? r - rows + H : -1
            memcpy(dst + c0, src >= 0 ? (r < cut ? paneTop : paneEnd).p + src * W + c0 : bg.p + c0, n * 4)
        }
        side(0, l.left, l.cutL)
        side(W - l.right, l.right, l.cutR)
    }

    func result(space: CGColorSpace) -> CGImage? {
        guard let g = CGContext(data: nil, width: W, height: rows, bitsPerComponent: 8, bytesPerRow: W * 4, space: space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        let l = arrange(), out = g.data!.assumingMemoryBound(to: UInt32.self)
        Self.bands(rows) { a, b in for r in a..<b { row(r, into: out + r * W, l) } }
        return g.makeImage()
    }
}
