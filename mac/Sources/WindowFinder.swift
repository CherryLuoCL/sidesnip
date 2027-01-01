import Foundation
import CoreGraphics

/// The window layout at the moment of the capture, so hovering can suggest a window. Front to back.
enum WindowFinder {
    static func snapshot() -> [CGRect] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &n)
        return pick(list, displays: ids.prefix(Int(n)).map { CGDisplayBounds($0) }, me: getpid())
    }

    static func pick(_ list: [[String: Any]], displays: [CGRect], me: pid_t) -> [CGRect] {
        list.compactMap { w in
            guard let layer = w[kCGWindowLayer as String] as? Int, let d = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: d), r.width >= 10, r.height >= 10,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0, w[kCGWindowOwnerPID as String] as? pid_t != me else { return nil }
            // Ordinary, floating and dialog windows; from 24 up the menu bar, its items and open menus. In between are the
            // Dock's invisible full-screen window and the like.
            guard [0, 3, 8].contains(layer) || layer >= 24 else { return nil }
            if layer != 0 && displays.contains(where: { r.contains($0) }) { return nil }      // invisible cover over everything
            return r
        }
    }

    static func at(_ p: CGPoint, in windows: [CGRect], monitor: CGRect) -> CGRect { windows.first { $0.contains(p) } ?? monitor }
}
