import CoreGraphics

enum Theme {
    static func rgb(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: a)
    }
    static let accent = rgb(22, 119, 255), bar = rgb(250, 250, 250), hover = rgb(233, 233, 233), line = rgb(224, 224, 224)
    static let ink = rgb(76, 76, 76), faint = rgb(163, 163, 163), red = rgb(250, 81, 81), white = rgb(255, 255, 255)
    static let shade = rgb(0, 0, 0, 140.0 / 255)          // about 55 % black over everything outside the region
    static let palette = [
        rgb(250, 81, 81), rgb(255, 195, 0), rgb(7, 193, 96), rgb(16, 174, 255),
        rgb(100, 103, 239), rgb(0, 0, 0), rgb(140, 140, 140), rgb(255, 255, 255),
    ]

    static func round(_ r: CGRect, _ radius: CGFloat) -> CGPath { CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil) }
}

enum Tool: String { case none, rect, ellipse, arrow, pen, mosaic, text }
