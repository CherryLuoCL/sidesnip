import AppKit
// Writes the pictures for AppIcon.icns into a folder and, given a second path, the icon for Windows; see build.sh icon.
func png(_ px: Int, margin: CGFloat) -> Data {
    let g = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    Logo.icon(g, CGFloat(px), margin: margin)
    return NSBitmapImageRep(cgImage: g.makeImage()!).representation(using: .png, properties: [:])!
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
// No pictures for 16 and 32 pixels on ordinary displays: the system would put those on a gray tile, but makes good ones from the larger.
for n in [16, 32, 128, 256, 512] { for k in [1, 2] where n * k > 32 || k == 2 {
    try! png(n * k, margin: 100).write(to: folder.appendingPathComponent("icon_\(n)x\(n)\(k == 2 ? "@2x" : "").png"))
} }
if CommandLine.arguments.count > 2 {
    let sizes = [16, 20, 24, 32, 48, 64, 256], pictures = sizes.map { png($0, margin: 28) }
    var d = Data([0, 0, 1, 0, UInt8(sizes.count), 0]), at = 6 + 16 * sizes.count
    func le(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(v >> (8 * $0) & 255) } }
    for (s, p) in zip(sizes, pictures) { d += [UInt8(s & 255), UInt8(s & 255), 0, 0] + le(1, 2) + le(32, 2) + le(p.count, 4) + le(at, 4); at += p.count }
    for p in pictures { d += p }
    try! d.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
}
