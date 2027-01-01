import CoreGraphics
import Foundation

/// Joins frames on its own thread, strictly in order and without skipping any, while another thread delivers them.
/// The preview is brought up to date in between; it may lag a little, the joining never waits for it.
final class Joiner {
    static let start = "向上或向下滚动，自动拼接", tooFast = "滚得太快，往回滚一点", tooLong = "已到最大长度"
    /// This long without movement counts as standing still.
    static let restTime = 0.15
    /// A single frame that does not fit is not worth a warning; the next one mostly does.
    static let lostTime = 0.05

    let W: Int, H: Int, thumb: Thumb
    var onPreview: () -> Void = {}                   // on the joining thread

    let st: Stitcher
    private let cond = NSCondition()                 // guards everything down to `closed`
    private var queue: [Pixels] = [], free: [Pixels] = []
    private var spare: Int                           // buffers that may still be allocated; they bridge a slow moment
    private var last: Pixels?, lastJoined = false    // newest frame; kept for comparison, so not reused yet
    private var lastChange = DispatchTime.now().uptimeNanoseconds
    private var text: String? = Joiner.start
    private var closed = false
    private var counts = (captured: 0, lost: 0, joinMs: 0.0)
    private let ended = DispatchSemaphore(value: 0)

    init(width: Int, height: Int, scale: Int, thumbWidth: Int) {
        W = width; H = height
        st = Stitcher(width: width, height: height, scale: scale)
        thumb = Thumb(width: thumbWidth)
        spare = max(6, min(48, 256_000_000 / (4 * width * height)))
        let t = Thread { [self] in run(); ended.signal() }
        t.name = "Sidesnip join"
        t.qualityOfService = .userInteractive
        t.stackSize = 4 << 20
        t.start()
    }

    var hint: String? { cond.withLock { text } }
    var stats: (captured: Int, lost: Int, joinMs: Double) { cond.withLock { counts } }
    /// Seconds since the picture last changed.
    var quiet: Double { cond.withLock { Double(DispatchTime.now().uptimeNanoseconds - lastChange) / 1e9 } }

    /// An empty frame to fill, or nil when joining is too far behind.
    func take() -> Pixels? {
        cond.lock()
        defer { cond.unlock() }
        let until = Date().addingTimeInterval(0.05)
        while free.isEmpty && spare == 0 { if !cond.wait(until: until) { return nil } }
        if let f = free.popLast() { return f }
        spare -= 1
        return Pixels(raw: W * H)
    }

    /// The next frame. One that is exactly like the one before is dropped.
    func offer(_ f: Pixels) {
        let before = cond.withLock { last }
        let same = before.map { memcmp($0.p, f.p, W * H * 4) == 0 } ?? false
        cond.withLock {
            if same || closed { free.append(f) } else {
                if let before, lastJoined { free.append(before) }
                last = f; lastJoined = false
                lastChange = DispatchTime.now().uptimeNanoseconds
                counts.captured += 1
                queue.append(f)
            }
            cond.broadcast()
        }
    }

    /// Joins what is waiting and gives the finished picture; nil if there never was a frame.
    func finish(space: CGColorSpace) -> CGImage? {
        close()
        return st.rows > 0 ? st.result(space: space) : nil
    }

    func close() {
        cond.withLock { closed = true; cond.broadcast() }
        ended.wait()
        ended.signal()
    }

    private func run() {
        var dirty = false, unsettled = false, shown = 0.0, moved = 0.0, lostAt: Double?
        func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
        while true {
            cond.lock()
            if queue.isEmpty && !closed {
                var wait = 0.5
                if dirty { wait = min(wait, shown + 0.008 - now()) }
                if unsettled { wait = min(wait, moved + Self.restTime - now()) }
                if let lostAt, text != Self.tooFast { wait = min(wait, lostAt + Self.lostTime - now()) }
                if wait > 0 { cond.wait(until: Date().addingTimeInterval(wait)) }
            }
            let f = queue.isEmpty ? nil : queue.removeFirst(), backlog = !queue.isEmpty, end = closed && f == nil, stopping = closed
            cond.unlock()

            if let f {
                let t = now(), r = st.add(f)
                cond.withLock {
                    if f === last { lastJoined = true } else { free.append(f) }
                    let old = text
                    switch r {
                    case .lost: counts.lost += 1
                    case .full: text = Self.tooLong
                    case .first: break
                    case .same: if old == Self.tooFast { text = nil }
                    case .added, .moved: text = nil
                    }
                    if r != .same || old != text { dirty = true }
                    counts.joinMs += (now() - t) * 1000
                    cond.broadcast()
                }
                if r == .added || r == .moved { unsettled = true; moved = now() }
                if r != .lost { lostAt = nil } else if lostAt == nil { lostAt = now() }
            }
            if let t = lostAt, now() - t >= Self.lostTime {
                cond.withLock { if text != Self.tooFast { text = Self.tooFast; dirty = true } }
            }
            if end || (unsettled && now() - moved >= Self.restTime) {
                unsettled = false
                if st.settle() { dirty = true }
            }
            if end { return }
            if dirty && !stopping && now() - shown >= (backlog ? 0.033 : 0.008) {
                dirty = false
                thumb.update(st)
                shown = now()
                onPreview()
            }
        }
    }
}
