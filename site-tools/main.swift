import AppKit
// Pictures for the website: the app's own interface over an example page. See make.sh.
_ = NSApplication.shared
let a = CommandLine.arguments
func load(_ f: String) -> CGImage { CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(URL(fileURLWithPath: f) as CFURL, nil)!, 0, nil)! }
func save(_ i: CGImage, _ f: String) { try! NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: f)) }
let m = Monitor(id: 1, frame: CGRect(x: 0, y: 0, width: 1400, height: 800), scale: 2, image: load(a[1]))
let o = Overlay(monitors: [m], windows: [CGRect(x: 200, y: 52, width: 1000, height: 680)], pointer: CGPoint(x: 700, y: 400))
o.onEnd = { _ in true }
func go(_ p: [CGPoint]) {
    o.mouseMoved(p[0]); o.mouseDown(p[0], clicks: 1)
    for (q, r) in zip(p, p.dropFirst()) { for i in 1...10 { let t = CGFloat(i) / 10; o.mouseMoved(CGPoint(x: q.x + (r.x - q.x) * t, y: q.y + (r.y - q.y) * t), shift: false) } }
    o.mouseUp(p.last!)
}
func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
func tap(_ id: String, _ arg: Int = 0) { go([o.center(of: id, arg)!]) }
go([P(214, 110), P(1186, 640)])
tap("ellipse"); tap("size", 1); tap("color", 3); go([P(230, 446), P(352, 522)])
tap("rect"); tap("color", 0); go([P(598, 450), P(702, 520)])
tap("arrow"); go([P(796, 485), P(710, 485)])
tap("mosaic"); tap("size", 2); go([P(393, 620), P(458, 620)])
tap("text"); tap("size", 1); tap("color", 0); o.typed = { "十月底去最好" }
go([P(806, 470)]); go([P(1120, 560)])
save(OverlayView(core: o, monitor: m).snapshot()!, a[2])
