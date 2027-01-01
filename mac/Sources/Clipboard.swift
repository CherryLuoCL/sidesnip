import AppKit
import ImageIO
import UniformTypeIdentifiers

enum Clipboard {
    /// Same pixels, no alpha channel, so no app pastes it as transparent or on black.
    static func opaque(_ image: CGImage) -> CGImage? {
        if [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo), image.colorSpace?.model == .rgb { return image }      // nothing to do; a long one is large
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let g = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        g.interpolationQuality = .none
        g.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return g.makeImage()
    }

    /// The DPI tag only tells apps the natural size; every pixel is kept.
    static func encode(_ image: CGImage, as type: UTType, scale: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, image, [kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale,
                                            kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        return CGImageDestinationFinalize(d) ? data as Data : nil
    }

    /// PNG for apps that want it lossless, TIFF as the ordinary bitmap.
    struct Encoded: Sendable { let png, tiff: Data }

    /// Slow (a full screen of pixels), so call it off the main thread.
    static func encode(_ shot: Shot) -> Encoded? {
        guard let image = opaque(shot.image),
              let png = encode(image, as: .png, scale: shot.scale),
              let tiff = encode(image, as: .tiff, scale: shot.scale) else { return nil }
        return Encoded(png: png, tiff: tiff)
    }

    static func write(_ e: Encoded, to board: NSPasteboard = .general) -> Bool {
        let item = NSPasteboardItem()
        item.setData(e.png, forType: .png)
        item.setData(e.tiff, forType: .tiff)
        board.clearContents()
        return board.writeObjects([item])
    }
}
