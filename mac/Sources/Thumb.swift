import Foundation

/// Small live copy of the long image. Only the parts that changed are scaled again. Its rows are counted from the top of the
/// first frame, so what is already there stays valid when the picture grows upwards.
final class Thumb {
    let W: Int
    private let gate = NSLock()
    private var pix = Pixels(0, 0), rows = 0, focus = 0
    private var first = 0, above = 0, below = 0, shown = Stitcher.Layout()

    init(width: Int) { W = width }

    /// Pixels, rows, and the row at the middle of what is on screen now. Only valid inside the call.
    func read<R>(_ body: (UnsafePointer<UInt32>, _ rows: Int, _ focus: Int) -> R) -> R { gate.withLock { body(pix.p, rows, focus) } }

    /// Rounds down, also for rows above the first frame, which are negative.
    private static func div(_ a: Int, _ b: Int) -> Int { a >= 0 ? a / b : -((-a + b - 1) / b) }

    func update(_ st: Stitcher) {
        let l = st.arrange(), up = st.above, down = st.rows - up             // extent above and below the first frame's top
        let k0 = Self.div(-up * W, st.W), k1 = max(k0 + 1, Self.div(down * W, st.W))
        let all = rows == 0 || l != shown || up < above || down < below      // it only gets shorter after a page sprang back
        let t = st.takeTouched()
        let from = all ? k0 : max(k0, Self.div(t.lowerBound * W, st.W) - 1), to = all ? k1 : min(k1, Self.div(t.upperBound * W, st.W) + 2)
        let part = from < to ? scale(st, l, from, to) : nil
        gate.withLock {
            let n = k1 - k0, shift = all ? 0 : first - k0                    // old rows move down by what was put above them
            if pix.count < n * W || shift > 0 {
                let to = pix.count < n * W ? Pixels(raw: n * W * 2) : pix
                memmove(to.p + shift * W, pix.p, max(0, min(rows, n - shift)) * W * 4)
                pix = to
            }
            if let part { memcpy(pix.p + (from - k0) * W, part.p, part.count * 4) }
            rows = n; first = k0
            focus = (st.top + st.H / 2) * W / st.W
        }
        above = up; below = down; shown = l
    }

    private func scale(_ st: Stitcher, _ l: Stitcher.Layout, _ from: Int, _ to: Int) -> Pixels {
        let W = W, part = Pixels((to - from) * W, 0)
        let start = (0...W).map { ($0 * st.W + W - 1) / W }                  // first source column of each thumbnail column
        Stitcher.bands(to - from) { a, b in
            let src = Pixels(raw: st.W), sum = Buffer(W, SIMD4<UInt32>())
            for k in (from + a)..<(from + b) {
                for x in 0..<W { sum.p[x] = .zero }
                let r0 = max(0, min(st.rows - 1, Self.div(k * st.W, W) + st.above))
                let r1 = min(st.rows, max(r0 + 1, Self.div((k + 1) * st.W, W) + st.above))
                for r in r0..<r1 {
                    st.row(r, into: src.p, l)
                    for x in 0..<W {
                        var red: UInt32 = 0, green: UInt32 = 0, blue: UInt32 = 0
                        for c in start[x]..<start[x + 1] { let v = src.p[c]; red &+= v >> 16 & 255; green &+= v >> 8 & 255; blue &+= v & 255 }
                        sum.p[x] &+= SIMD4(red, green, blue, UInt32(start[x + 1] - start[x]))
                    }
                }
                let out = part.p + (k - from) * W
                for x in 0..<W where sum.p[x].w > 0 {
                    let v = sum.p[x]
                    out[x] = 255 << 24 | (v.x / v.w) << 16 | (v.y / v.w) << 8 | v.z / v.w
                }
            }
        }
        return part
    }
}
