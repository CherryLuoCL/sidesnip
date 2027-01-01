import CoreGraphics
import Foundation

/// Plain memory that belongs to one object. Arrays would check every access, which is too slow for whole frames.
/// Large pieces come straight from the system and go back to it at once; otherwise they would stay taken long after a long screenshot.
final class Buffer<T> {
    let p: UnsafeMutablePointer<T>, count: Int
    private let mapped: Int
    convenience init(_ n: Int, _ zero: T) { self.init(raw: n); p.initialize(repeating: zero, count: max(1, n)) }
    /// Not cleared: for memory that is written before it is read.
    init(raw n: Int) {
        count = n
        let size = n * MemoryLayout<T>.stride
        if size >= 4 << 20, let m = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0), m != MAP_FAILED {
            p = m.bindMemory(to: T.self, capacity: n); mapped = size
        } else { p = .allocate(capacity: max(1, n)); mapped = 0 }
    }
    deinit { if mapped > 0 { munmap(p, mapped) } else { p.deallocate() } }
}
typealias Pixels = Buffer<UInt32>       // 0xAARRGGBB, rows from the top without gaps

/// Joins successive captures of one scrolling region into a tall image. Finds how far the content moved between two frames,
/// down or up, so the picture grows at either end. Parts that do not scroll (title, input box, side panes) appear once in the result.
/// Not thread-safe: one thread feeds it and reads from it.
final class Stitcher {
    enum Feed { case first, same, added, moved, lost, full }
    /// How the panes are shown: their upper part (cut rows) at the top, the rest at the very bottom, background between.
    /// A narrow strip at the right is only the edge of the window or of an input box. It is shown as it is at the top and bottom
    /// of the picture (stripTop, stripEnd rows) and smooth between. Corners: how far what is outside a window's round lower corner
    /// reaches into a pane, for every row from the lowest one up; it is shown at the bottom of the picture only.
    struct Layout: Equatable { var left = 0, right = 0, cutL = 0, cutR = 0, strip = 0, stripTop = 0, stripEnd = 0, cornerL: [Int] = [], cornerR: [Int] = [], version = 0 }

    static let maxRows = 30000
    private static let sums = 8, best = 16, zones = 24, piece = 512
    let W: Int, H: Int
    #if WEBTEST
    var trace: ((Stitcher, UnsafePointer<UInt32>, Int, Int, Int) -> Void)?
    var reference: UnsafePointer<UInt32> { UnsafePointer(last.p) }
    var sides: (Int, Int) { (lo, hi) }
    #endif
    private let s: Int                                       // pixels per point; sizes that belong to things on screen grow with it
    private let usable: Int
    private var blocks: [Int: Pixels] = [:]                  // the picture, in pieces; counted from the first frame's top
    private let place = Buffer(2 * Stitcher.maxRows, Stitcher.never)      // per row of the picture, counted likewise: the row of the window it was taken from, how good that was
    private static let never: Int32 = -1, floated: Int32 = 1 << 20       //   depends on where title and foot are; floated: something was over it
    private var touched = (Int.max, Int.min)
    private var cover = (0, 0)                               // rows at the top and bottom that the last search took for title and foot
    private var last: Pixels, first: Pixels
    private var started = false
    private var rested = false
    private let still: Buffer<Int>, moved: Buffer<Int>, noise: Buffer<Int>  // per column: rows proving that it is fixed / that it scrolls / neither
    private let spots: Buffer<Int>                           // per column: the same rows as in still, by their place on the screen
    private var paper: Pixels?                               // per column: the colour that fills most of it
    private let bg: Pixels, bgKnown: Buffer<Bool>
    private var lo = 0, hi: Int, lastShift = 0, span = 0, spanTop = 0
    private var head = Int.max                               // rows above everything that scrolls
    private(set) var top = 0                                 // where the last frame sits
    private(set) var rows = 0
    private(set) var above = 0                               // rows that were added above the first frame
    private var titles = Fixed(), feet = Fixed(), headMax = 0, footMax = 0  // rows at the top and bottom that do not scroll
    private var paneTop: Pixels, paneEnd: Pixels, paneVersion = 0                // panes as they were at the two ends of the picture
    private var ref: Pixels                                  // a frame from at least an eighth of the window ago
    private var refAt = 0                                    // where it sits, from the first frame's top
    private var rest: Pixels                                 // the frame when the page last came to rest
    private var restTop = 0, restEnd: Int                    // farthest places where the page came to rest, from the first frame's top

    init(width: Int, height: Int, scale: Int = 1) {
        W = width; H = height; s = max(1, scale)
        still = Buffer(W, 0); moved = Buffer(W, 0); noise = Buffer(W, 0)
        bg = Buffer(W, 0); bgKnown = Buffer(W, false)
        spots = Buffer(W * Self.zones, 0)
        last = Pixels(raw: W * H); first = Pixels(raw: W * H); rest = Pixels(raw: W * H); ref = Pixels(raw: W * H)
        paneTop = first; paneEnd = first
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

    /// Where a row of the picture is kept. Pieces are added as it grows, so nothing is ever copied or held in reserve.
    private func at(_ row: Int) -> UnsafeMutablePointer<UInt32> {
        let y = row - above, k = Self.block(y)
        return blocks[k]!.p + (y - k * Self.piece) * W
    }
    private static func block(_ y: Int) -> Int { y >= 0 ? y / piece : -((piece - 1 - y) / piece) }
    private func grade(_ row: Int) -> UnsafeMutablePointer<Int32> { place.p + Self.maxRows + row - above }

    /// Makes space for these rows of the picture.
    private func reserve(_ from: Int, _ to: Int) {
        if from >= to { return }
        for k in Self.block(from - above)...Self.block(to - 1 - above) where blocks[k] == nil { blocks[k] = Pixels(raw: Self.piece * W) }
        for r in from..<to { grade(r).pointee = Self.never }
    }

    /// Takes these rows of a frame over into the picture, at the place where the window is now.
    private func put(_ f: UnsafePointer<UInt32>, _ from: Int, _ to: Int) {
        for r in from..<max(from, to) { memcpy(at(top + r), f + r * W, W * 4); grade(top + r).pointee = Int32(r) }
    }

    private func copy(_ from: UnsafePointer<UInt32>, _ to: UnsafeMutablePointer<UInt32>, rows n: Int) {
        if n > 0 { memcpy(to, from, n * W * 4) }
    }

    /// Takes the buffer itself, so that the frame cannot be freed while it is being read.
    func add(_ frame: Pixels) -> Feed { withExtendedLifetime(frame) { add(frame.p) } }

    private func add(_ f: UnsafePointer<UInt32>) -> Feed {
        if !started {
            started = true
            copy(f, last.p, rows: H); copy(f, first.p, rows: H); copy(f, rest.p, rows: H); copy(f, ref.p, rows: H)
            rows = H
            reserve(0, H); put(f, 0, H)
            touch(0, H)
            return .first
        }
        var t = 0, e = H
        while t < H && sameRow(f, t) { t += 1 }
        if t == H { return .same }
        while e > t && sameRow(f, e - 1) { e -= 1 }

        if resting(f, t, e) && inPlace(f, t, e) { return .same }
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
        span = e - t; spanTop = t
        if t > 0 { head = min(head, t) }
        let title = max(titles.usual, t), bottom = max(feet.usual, H - e)
        titles.note(t); feet.note(H - e)
        footMax = max(footMax, H - e); headMax = max(headMax, t)
        if up + down > 0 {
            rows += up + down; above += up
            reserve(0, up); reserve(rows - down, rows)
            // Panes are shown at the two ends, so growing also changes what is shown a window's height from the old end.
            if down > 0 { touch(rows - down - H, rows) }
            if up > 0 { touch(0, up + H) }
        }
        store(f, max(title, cover.0), max(bottom, cover.1), d)
        refresh(f, max(title, cover.0), H - max(bottom, cover.1), d)
        copy(f, last.p, rows: H)
        return up + down > 0 ? .added : .moved
    }

    /// Takes over what this frame shows better than the picture does so far. Titles, input boxes and floating buttons are near the
    /// edges of the window, so every row is kept as it was when it was farthest from them; nobody has to know how tall they are,
    /// though it helps.
    private func store(_ f: UnsafePointer<UInt32>, _ title: Int, _ bottom: Int, _ d: Int) {
        let gone = top - above - refAt, far = abs(gone) >= H / 8, clear = H / 12     // since the older frame that is kept for comparison
        let W = W, H = H, place = grade(top), ref = ref.p, last = last.p, lo = lo, hi = hi
        Self.bands(H) { x, y in
            for r in x..<y {
                let out = at(top + r), new = f + r * W
                /// How far a row of the window is from title and foot.
                func depth(_ at: Int32) -> Int {
                    if at == Self.never { return Int.min }
                    let q = Int(at & (Self.floated - 1)), v = min(q - title, H - 1 - q - bottom)
                    return at >= Self.floated ? min(v, -1) : v < 0 ? v - H : v       // under title or foot is worse than any other view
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
                // Entries of a list may seem to have stayed when it moved by about their distance. In the middle of the window hardly
                // anything floats, so there even such a row is better than one from near an edge, which an input box may have covered.
                func outer(_ q: Int, _ part: Int) -> Bool { q < H / part || q >= H - H / part }
                let doubtful = at >= Self.floated && before >= 0 && !outer(r, 5) && outer(Int(place[r]), 4) && depth(Int32(r)) > before
                if depth(at) > before || doubtful {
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

    /// A photo may have finished loading since a row was seen best. Goes from the middle outwards and takes over rows that moved along
    /// with the page, up to the first one that did not: there something floats.
    private func refresh(_ f: UnsafePointer<UInt32>, _ from: Int, _ to: Int, _ d: Int) {
        if from >= to { return }
        let mid = (from + to) / 2, n = hi - lo, last = last.p, W = W, H = H, lo = lo
        let state = Buffer<Int8>(to - from, 0)               // 1: the row went along with the page, 2: and is not the same as what was here
        Self.bands(to - from) { a, b in
            for r in (from + a)..<(from + b) where r + d >= 0 && r + d < H && Self.equal(f + r * W + lo, last + (r + d) * W + lo, n) {
                state.p[r - from] = sameRow(f, r) ? 1 : 2
            }
        }
        var y0 = mid, y1 = mid, r = mid                      // rows that certainly belong to the page
        while r < to && state.p[r - from] > 0 {
            r += 1
            if state.p[r - 1 - from] == 2 { y1 = r }         // an even area looks the same when it stands still; only counts if the page goes on behind it
        }
        r = mid - 1
        while r >= from && state.p[r - from] > 0 { if state.p[r - from] == 2 { y0 = r }; r -= 1 }
        Self.bands(y1 - y0) { a, b in
            for r in (y0 + a)..<(y0 + b) where grade(top + r).pointee != Int32(r) { memcpy(at(top + r), f + r * W, W * 4) }       // else it was taken over just now
        }
    }
    private static func equal(_ a: UnsafePointer<UInt32>, _ b: UnsafePointer<UInt32>, _ n: Int) -> Bool {
        var i = 0
        while i < n {                                        // in pieces: the inner loop runs on many pixels at once
            let end = min(n, i + 256)
            var other: UInt32 = 0
            for c in i..<end { other |= (a[c] ^ b[c]) & 0xFFFFFF }
            if other != 0 { return false }
            i = end
        }
        return true
    }

    /// A highlight that follows the pointer through a list looks just like a list that scrolls by one entry. The difference: around
    /// it, in the part that changed all over while scrolling, text stands where it was. Needs text on both sides or much on one.
    private func resting(_ f: UnsafePointer<UInt32>, _ t: Int, _ e: Int) -> Bool {
        if span == 0 || (e - t) * 2 > span { return false }
        let step = max(1, (hi - lo) / 220)
        var stayed = 0
        // The lowest third is left out: an input box stands still there while the page scrolls.
        for r in (spanTop + 1)..<max(spanTop + 1, spanTop + span * 2 / 3) where r < t || r > e {
            for i in stride(from: r * W + lo, to: r * W + hi, by: step) where abs(Self.lum(f[i]) - Self.lum(f[i - W])) > 20 { stayed += 1; break }
        }
        return stayed >= 24 * s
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
            let stays = (0..<foot).allSatisfy { same(at(rows - foot + $0), last.p + (H - foot + $0) * W) }
            if stays && blank(from: rows - foot - after, to: rows - foot) || blank(from: rows - after, to: rows) {
                rows = top + H
                let t = max(title, min(H * 2 / 3, H - footMax))         // what is above that is there already
                put(last.p, t, H)
                touch(0, rows)
                cut = true
            }
        }
        if top > 0 && top - above <= restTop {
            let stays = (0..<title).allSatisfy { same(at($0), last.p + $0 * W) }
            if stays && blank(from: title, to: title + top) || blank(from: 0, to: top) {
                rows -= top; above -= top; top = 0
                put(last.p, 0, min(H - foot, max(H / 3, headMax)))
                touch(0, rows)
                cut = true
            }
        }
        restTop = min(restTop, top - above)
        restEnd = max(restEnd, top + H - above)
        // A title or pane that only sticks after a while looks different at the very top of a page. Show it as it is there.
        for (here, p) in [(top == 0, \Stitcher.paneTop), (top + H == rows, \Stitcher.paneEnd)] where here && rows > H && memcmp(self[keyPath: p].p, last.p, W * H * 4) != 0 {
            if self[keyPath: p] === first { self[keyPath: p] = Pixels(raw: W * H) }
            copy(last.p, self[keyPath: p].p, rows: H)
            paneVersion += 1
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
            let p = at(r)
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
        // The picture takes over the change from the middle outwards, as far as it shows what was on screen until now. Where it does
        // not, something that floats over the page was left out of it: a blinking caret must not get in this way.
        for dir in [-1, 1] {
            var r = dir < 0 ? H / 2 - 1 : H / 2
            while r >= 0 && r < H && Self.equal(at(top + r) + lo, last.p + r * W + lo, hi - lo) {
                if r >= t && r < e { memcpy(at(top + r), f + r * W, W * 4) }
                r += dir
            }
        }
        copy(f, last.p, rows: H)
        for r in t..<e {
            let g = grade(top + r), q = Int(g.pointee & (Self.floated - 1))
            if g.pointee == Self.never || min(r - titles.usual, H - 1 - r - feet.usual) >= min(q - titles.usual, H - 1 - q - feet.usual) { put(f, r, r + 1) }
        }
        touch(top + t, top + e)
        return true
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
        var found = 0, foundRatio = Double.infinity, ratios: [(d: Int, ratio: Double, seen: Int)] = []
        var good = 0, goodSeen = 0, goodScore = Double.infinity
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
            ratios.append((d, ratio, seen))
            if ratio < foundRatio { foundRatio = ratio; found = d }
            // A small overlap may fit by chance, so of two shifts that fit, one that is proven by more of the page is preferred.
            let near = abs(d) * 10 < m * 6, score = ratio + 0.2 * Double(abs(d)) / Double(m)
            if ratio < 0.25 && score < goodScore { goodScore = score; good = d; goodSeen = seen }
            if ratio < 0.01 && near { break }
        }
        if good != 0 && abs(good) * 10 < m * 6 { return good }
        // Nothing fits well, or only a narrow strip does, which may be chance: see where most bands fit.
        let bands = cand[0..<have].map { ($0, fitsInBands(a.p, b.p, still0.p, fixed.p, m, n, $0)) }
        if good != 0 {
            for (d, fit) in bands where fit.share >= 0.5 && fit.proof > 3 * goodSeen { goodSeen = fit.proof; good = d }
            return good
        }
        // Text that fades out and the blank inside of titles spoil the count when little overlaps. Then it has to stand out clearly.
        if foundRatio < 0.4 && !ratios.contains(where: { abs($0.d - found) > 2 && $0.ratio < 2 * foundRatio }) { return found }
        let d = elect(fa.p, fb.p, fixed.p, m, limit)
        if d != 0 { return d }
        var most = (d: 0, share: 0.0), next = 0.0
        for (d, fit) in bands { if fit.share > most.share { next = most.share; most = (d, fit.share) } else { next = max(next, fit.share) } }
        return most.share >= 0.5 && most.share > next * 1.5 ? most.d : 0
    }

    /// Things that float over the page (an input box, a button, a label) do not fit any shift and can spoil the overall result. So does
    /// a highlight under the pointer. They spoil only a few bands, though, while the rest fits exactly. With a wrong shift nearly every
    /// line of text is wrong. Returns the share of the content that lies in bands that fit, and how much that is.
    private func fitsInBands(_ a: UnsafePointer<Int32>, _ b: UnsafePointer<Int32>, _ still0: UnsafePointer<Int>, _ fixed: UnsafePointer<Bool>,
                             _ m: Int, _ n: Int, _ d: Int) -> (share: Double, proof: Int) {
        let count = 24, r0 = max(1, 1 - d), r1 = min(m, m - d), rows = r1 - r0
        if rows < count * 4 { return (0, 0) }
        let bad = Buffer<Int32>(count * n, 0), info = Buffer<Int32>(count * n, 0)
        for r in r0..<r1 where !fixed[r] && !fixed[r + d] {
            let p = a + r * n, q = b + (r + d) * n, p1 = p - n, q1 = q - n, k = (r - r0) * count / rows * n, bp = bad.p + k, ip = info.p + k
            for i in 0..<n {
                bp[i] &+= abs(p[i] &- q[i]) > 20 ? 1 : 0
                ip[i] &+= max(abs(p[i] &- p1[i]), abs(q[i] &- q1[i])) > 20 ? 1 : 0
            }
        }
        // The other columns belong to a side pane, as above.
        let use = (0..<n).map { i in still0[i] * rows >= (0..<count).reduce(0) { $0 + Int(bad.p[$1 * n + i]) } * m }
        var all = 0, good = 0, fit = 0
        for k in 0..<count {
            var wrong = 0, seen = 0
            for i in 0..<n where use[i] { wrong += Int(bad.p[k * n + i]); seen += Int(info.p[k * n + i]) }
            all += seen
            if seen >= 20 * s && wrong * 20 <= seen { good += seen; fit += 1 }
        }
        return fit >= 5 && good >= 200 * s ? (Double(good) / Double(all), good) : (0, 0)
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
        let from = max(t, t - d), n = min(e, e - d) - from, step = max(2, n / 300), W = W, H = H, last = last.p, zones = Self.zones
        let still = still.p, moved = moved.p, noise = noise.p, spots = spots.p
        if paper == nil { paper = usualColours(f) }
        let paper = paper!.p
        // An input box that is wider than the text beside it also stands still, but only at the bottom, so that part has no say there:
        // neither in this frame nor in the last one, where after a fast move it is compared with rows much further up.
        let low = H * 2 / 3
        DispatchQueue.concurrentPerform(iterations: 1 + (W - 1) / 512) { part in      // by columns, so no two threads write the same counter
            let c0 = part * 512, c1 = min(W, c0 + 512)
            for r in stride(from: from, to: from + n, by: step) {
                let a = f + r * W, l = last + r * W, b = last + (r + d) * W, z = r * zones / H, high = max(r, r + d) < low
                for c in c0..<c1 {
                    if Self.near(a[c], paper[c]) { continue }        // empty ground looks the same whether it moves or not
                    let here = Self.near(a[c], l[c]), there = Self.near(a[c], b[c])
                    if here != there { if there { moved[c] += w } else if high { still[c] += w; spots[c * zones + z] += w } } else if !here && high { noise[c] += w }
                }
            }
        }
        lo = pane(fromRight: false)
        hi = min(usable, W - edge(fromRight: true))
    }

    /// The colour that fills most of each column, from a sample of its rows.
    private func usualColours(_ f: UnsafePointer<UInt32>) -> Pixels {
        let out = Pixels(raw: W), W = W, H = H, step = 1 + H / 300
        DispatchQueue.concurrentPerform(iterations: 1 + (W - 1) / 128) { part in
            for c in (part * 128)..<min(W, part * 128 + 128) {
                var count: [UInt32: Int] = [:], best = 0
                for r in stride(from: 0, to: H, by: step) {
                    let v = f[r * W + c], k = count[v, default: 0] + 1
                    count[v] = k
                    if k > best { best = k; out.p[c] = v }
                }
            }
        }
        return out
    }

    /// Over how many parts of the height a column has things that stand still. A side pane has entries at different heights,
    /// while a highlight under the pointer or a button stands still in one place only.
    private func extent(_ c: Int) -> (first: Int, last: Int)? {
        let z = spots.p + c * Self.zones
        guard let a = (0..<Self.zones).first(where: { z[$0] > 0 }), let b = (0..<Self.zones).last(where: { z[$0] > 0 }) else { return nil }
        return (a, b)
    }

    /// Width of what does not scroll at one side; 0 if there is nothing. Every column is judged by itself.
    private func edge(fromRight: Bool) -> Int {
        var sum = 0, width = 0, cols = 0, top = Self.zones, bottom = 0
        func column(_ i: Int) -> Int { fromRight ? W - 1 - i : i }
        for i in 0..<(W * 4 / 5) {
            let c = column(i), m = moved.p[c], k = still.p[c]
            if m > 4 && m > k { break }                             // this one really scrolls, so the pane ended before it
            guard k > m * 4, let e = extent(c) else { continue }
            // Where nothing ever scrolled, what is there belongs to the pane, even if this column has it in one place only.
            if e.last - e.first >= Self.zones / 6 || (m == 0 && k * 20 * cols >= sum) {
                sum += k; cols += 1; width = i + 1
                top = min(top, e.first); bottom = max(bottom, e.last)
            }
        }
        if sum < 200 * s || bottom == top { return 0 }
        // Take in what belongs to it right beside: rarer entries, a highlight. Not beyond a gap, where an input box may begin.
        var i = width
        while i * 5 < W * 4 && i <= width + 8 * s {
            let c = column(i), all = noise.p[c] + still.p[c]
            if moved.p[c] > still.p[c] + 2 * noise.p[c] { break }   // a highlight that vanishes looks like movement, one that appears like noise
            if all * 20 * cols > sum || (moved.p[c] == 0 && all > 0) { width = i + 1 }      // a few chance hits do not count
            i += 1
        }
        return width
    }

    /// Width of the pane at one side that does not scroll; 0 if there is none.
    private func pane(fromRight: Bool) -> Int {
        let width = edge(fromRight: fromRight)
        // The border of a fixed box, a column or two, does not make a pane.
        let firm = (0..<width).reduce(0) { let c = fromRight ? W - 1 - $1 : $1; return $0 + (still.p[c] > moved.p[c] ? 1 : 0) }
        return firm < 16 * s ? 0 : width
    }

    func arrange() -> Layout {
        var l = Layout()
        l.version = paneVersion
        if rows <= H { return l }
        let right = edge(fromRight: true)
        l.left = pane(fromRight: false)
        if right <= max(24 * s, W / 25) {
            l.strip = right
            if right > 0 {
                ground(W - right, W)
                l.stripTop = head < H / 2 ? head : 0
                // All of the input box, if that is taller.
                let even = (H / 2...H * 3 / 4).last { r in (W - right..<W).allSatisfy { Self.near(first.p[r * W + $0], bg.p[$0]) } }
                l.stripEnd = even.map { H - $0 - 1 } ?? H / 4
            }
        } else { l.right = pane(fromRight: true) }
        if l.left + l.right + l.strip >= W { return Layout(version: l.version) }
        l.cutL = cut(0, l.left)
        l.cutR = cut(W - l.right, W)
        if l.left > 0 { l.cornerL = corner(l.left, fromRight: false) }
        if l.right > 0 { l.cornerR = corner(l.right, fromRight: true) }
        return l
    }

    private func corner(_ width: Int, fromRight: Bool) -> [Int] {
        let most = min(40 * s, width / 2, H / 4)
        func outside(_ r: Int) -> Int {
            var n = 0
            while n < most, case let c = fromRight ? W - 1 - n : n, !Self.near(first.p[r * W + c], bg.p[c]) { n += 1 }
            return n
        }
        var out: [Int] = []
        for i in 0..<most {
            let n = outside(H - 1 - i)
            if n == most && i < 2 * s { out.append(0); continue }   // the outline of the window
            if n == 0 { break }
            if n == most || (out.last.map { $0 > 0 && n > $0 + s } ?? false) { return [] }       // it only gets narrower further up
            out.append(n)
        }
        guard out.count >= 3 * s, out.count < most, let widest = out.max(), widest >= 3 * s else { return [] }
        return out.map { min(width, ($0 == 0 ? widest : $0) + 2 * s) } + [Int](repeating: 2 * s, count: s)       // and the soft edge of it
    }

    private func ground(_ c0: Int, _ c1: Int) { for c in c0..<c1 where !bgKnown.p[c] { bg.p[c] = mostCommon(c); bgKnown.p[c] = true } }

    /// Where a pane is divided. A list stays in one piece at the top, however full it is. Only what stands apart from it at the
    /// bottom, like an account name below a wide empty space, goes to the bottom of the picture; so does the lower edge of the window.
    private func cut(_ c0: Int, _ c1: Int) -> Int {
        if c0 == c1 { return H }
        ground(c0, c1)
        func marked(_ r: Int, _ by: Int32) -> Int { let p = first.p + r * W; return (c0..<c1).reduce(0) { $0 + (Self.near(p[$1], bg.p[$1], by) ? 0 : 1) } }
        var best = H, size = H / 7, r = H
        while r > H / 4 {
            let bottom = r
            while r > H / 4 && marked(r - 1, 16) == 0 { r -= 1 }
            if bottom - r > size { size = bottom - r; best = bottom == H ? r + size / 2 : bottom - 4 * s }
            r -= 1
        }
        if best < H { return best }
        // The edge: one thin line through most of the pane, close to the bottom and right below an even bit.
        var line = H, lines = 0
        for r in stride(from: H - 1, through: max(2, H - 4 * s - H / 60), by: -1) where marked(r, 5) * 10 >= (c1 - c0) * 6 { line = r; lines += 1 }
        // The rounded corner of a window puts a few dots above it.
        return lines > 0 && lines <= 4 * s + H / 200 && line > 2 && marked(line - 1, 5) * 10 < c1 - c0 && marked(line - 2, 5) * 10 < c1 - c0 ? line - 2 : H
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
        memcpy(dst, at(r), W * 4)
        func side(_ c0: Int, _ n: Int, _ cut: Int) {
            if n == 0 { return }
            let src = r < cut ? r : r >= rows - (H - cut) ? r - rows + H : -1
            memcpy(dst + c0, src >= 0 ? (r < cut ? paneTop : paneEnd).p + src * W + c0 : bg.p + c0, n * 4)
        }
        side(0, l.left, l.cutL)
        side(W - l.right, l.right, l.cutR)
        func round(_ corner: [Int], _ cut: Int, _ c0: (Int) -> Int) {
            if corner.isEmpty { return }
            if r < cut && H - 1 - r >= 0 && H - 1 - r < corner.count { let n = corner[H - 1 - r], c = c0(n); memcpy(dst + c, bg.p + c, n * 4) }
            if rows - 1 - r < corner.count { let n = corner[rows - 1 - r], c = c0(n); memcpy(dst + c, paneEnd.p + (r - rows + H) * W + c, n * 4) }
        }
        round(l.cornerL, l.cutL) { _ in 0 }
        round(l.cornerR, l.cutR) { W - $0 }
        if l.strip > 0 {
            let c = W - l.strip, src = r < l.stripTop ? paneTop.p + r * W : r >= rows - l.stripEnd ? paneEnd.p + (r - rows + H) * W : bg.p
            memcpy(dst + c, src + c, l.strip * 4)
        }
    }

    /// The finished picture. `last`: nothing else will be asked of it, so everything is given back on the way.
    func result(space: CGColorSpace, last end: Bool = false) -> CGImage? {
        let l = arrange(), W = W, rows = rows, out = Pixels(raw: W * rows), step = 2 * Self.piece
        if end { let none = Pixels(raw: 0); last = none; ref = none; rest = none }
        for from in stride(from: 0, to: rows, by: step) {
            let n = min(step, rows - from)
            Self.bands(n) { a, b in for r in (from + a)..<(from + b) { row(r, into: out.p + r * W, l) } }
            if end { for k in blocks.keys where (k + 1) * Self.piece <= from + n - above { blocks[k] = nil } }
        }
        if end { blocks = [:] }
        // The picture uses this memory itself instead of a copy, and lets go of it in the end.
        guard let data = CGDataProvider(dataInfo: Unmanaged.passRetained(out).toOpaque(), data: out.p, size: W * rows * 4,
                                        releaseData: { me, _, _ in Unmanaged<Pixels>.fromOpaque(me!).release() }) else { return nil }
        return CGImage(width: W, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: W * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
