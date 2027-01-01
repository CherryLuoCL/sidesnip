import AppKit

// Test build of Sidesnip that records one region of the screen, told what to do by files in a folder; see web.mjs.
//   Sidesnip <folder>            region.json {"region":[x,y,w,h]} in; "ready" when frames arrive; "stop" ends it; long.png and stats.json out
//   Sidesnip compare a.png b.png [skipLeft skipRight skipTop skipBottom]      in pixels
setvbuf(stdout, nil, _IOLBF, 0)
let args = Array(CommandLine.arguments.dropFirst())

func pixels(_ file: String) -> (Pixels, Int, Int) {
    let i = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, nil)!, 0, nil)!
    let p = Pixels(i.width * i.height, 0)
    CGContext(data: p.p, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
              bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        .draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
    return (p, i.width, i.height)
}

if args.first == "compare" {
    let (a, aw, ah) = pixels(args[1]), (b, bw, bh) = pixels(args[2]), skip = (args.dropFirst(3).compactMap { Int($0) } + [0, 0, 0, 0])
    let w = min(aw, bw), h = min(ah, bh)
    var badRows = 0, off = 0, total = 0, runs: [(at: Int, rows: Int, x0: Int, x1: Int)] = []
    for y in skip[2]..<(h - skip[3]) {
        var bad = 0, x0 = w, x1 = 0
        for x in skip[0]..<(w - skip[1]) {
            // The reference may place text a fraction of a pixel differently, so a neighbour will do.
            let p = a.p[y * aw + x]
            func near(_ q: UInt32) -> Bool {
                max(abs(Int(p >> 16 & 255) - Int(q >> 16 & 255)), abs(Int(p >> 8 & 255) - Int(q >> 8 & 255)), abs(Int(p & 255) - Int(q & 255))) <= 64
            }
            var ok = near(b.p[y * bw + x])
            if !ok { for v in max(0, y - 1)...min(bh - 1, y + 1) { for u in max(0, x - 1)...min(bw - 1, x + 1) where near(b.p[v * bw + u]) { ok = true } } }
            if !ok { bad += 1; x0 = min(x0, x); x1 = max(x1, x) }
        }
        off += bad; total += w - skip[0] - skip[1]
        if bad < 8 { continue }                          // a few stray pixels are only different smoothing
        badRows += 1
        if let l = runs.last, y - l.at - l.rows < 12 { runs[runs.count - 1] = (l.at, y - l.at + 1, min(l.x0, x0), max(l.x1, x1)) } else { runs.append((y, 1, x0, x1)) }
    }
    let top = runs.sorted { $0.rows > $1.rows }.prefix(6).map { "[\($0.at),\($0.rows),\($0.x0),\($0.x1)]" }.joined(separator: ",")
    print("{\"size\":[\(aw),\(ah)],\"truth\":[\(bw),\(bh)],\"badRows\":\(badRows),\"longestBad\":\(runs.map(\.rows).max() ?? 0),\"runs\":[\(top)],\"badShare\":\(Double(off) / Double(max(1, total)))}")
    exit(0)
}

let folder = URL(fileURLWithPath: args[0])
func file(_ n: String) -> URL { folder.appendingPathComponent(n) }
func exists(_ n: String) -> Bool { FileManager.default.fileExists(atPath: file(n).path) }
func leave(_ s: String) -> Never { try? s.write(to: file("stats.json"), atomically: true, encoding: .utf8); exit(0) }

final class Recorder: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        guard CGPreflightScreenCaptureAccess() else { leave("{\"error\":\"no screen permission\"}") }
        let job = try! JSONSerialization.jsonObject(with: Data(contentsOf: file("region.json"))) as! [String: Any]
        let v = job["region"] as! [Double], region = CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
        Task { @MainActor in
            // The whole screen is never captured here; the display is only described.
            let id = CGMainDisplayID(), scale = NSScreen.screens.first { $0.displayID == id }!.backingScaleFactor
            let none = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGDisplayCopyColorSpace(id),
                                 bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!.makeImage()!
            let m = Monitor(id: id, frame: CGDisplayBounds(id), scale: scale, image: none)
            RegionStream.only = pid_t(job["pid"] as! Int)
            let l = LongShot(region: region, on: m), began = ContinuousClock.now
            var first = 0.0, hints = Set<String>()
            l.onDone = { shot, _ in
                let s = l.joiner.stats
                if let shot { try! Clipboard.encode(shot.image, as: .png, scale: 1)!.write(to: file("long.png")) }
                leave("{\"rows\":\(shot?.image.height ?? 0),\"captured\":\(s.captured),\"lost\":\(s.lost),\"joinMs\":\(s.joinMs / Double(max(1, s.captured))),\"firstFrameMs\":\(first),\"hints\":\(Array(hints))}")
            }
            var lines: [String] = [], dumped = 0
            l.joiner.st.trace = { st, f, t, e, d in
                lines.append("\(lines.count) t \(t) e \(e) d \(d) top \(st.top) rows \(st.rows) sides \(st.sides)")
                if d == 0, dumped < 4, e - t > 200 {
                    dumped += 1
                    for (n, p) in [("old", st.reference), ("new", f)] {
                        try? Data(bytes: p, count: st.W * st.H * 4).write(to: file("\(lines.count - 1)-\(n)-\(st.W)x\(st.H).raw"))
                    }
                }
                try? lines.joined(separator: "\n").write(to: file("trace.txt"), atomically: false, encoding: .utf8)
            }
            l.show()
            while !exists("stop") {
                try? await Task.sleep(for: .milliseconds(5))
                if let h = l.joiner.hint { hints.insert(h) }
                if first == 0, l.joiner.stats.captured > 0 {
                    first = (ContinuousClock.now - began) / .milliseconds(1)
                    try! "".write(to: file("ready"), atomically: true, encoding: .utf8)
                }
            }
            l.finish(.copy)
        }
    }
}
let app = NSApplication.shared, recorder = Recorder()
app.delegate = recorder
app.setActivationPolicy(.accessory)
app.run()
