import AppKit
import ScreenCaptureKit

struct Shot: Sendable {
    let image: CGImage          // full pixels, never scaled down to points
    let scale: CGFloat          // pixels per point
}

/// One frozen display. `frame` is in global points with the origin at the top left of the main display and y down,
/// like the window list and the mouse events. It can be negative.
struct Monitor: Sendable {
    let id: CGDirectDisplayID
    let frame: CGRect
    let scale: CGFloat
    let image: CGImage
    var notch: CGFloat = 0      // height at the top that the camera housing may hide
}

enum ScreenGrabber {
    struct Failure: LocalizedError { let errorDescription: String? }

    /// Freezes every display at the same moment.
    static func grabAll() async throws -> [Monitor] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let all = try await withThrowingTaskGroup(of: Monitor.self) { group in
            for display in content.displays { group.addTask { try await grab(display) } }
            return try await group.reduce(into: [Monitor]()) { $0.append($1) }
        }
        guard !all.isEmpty else { throw Failure(errorDescription: "没有找到显示器") }
        return all.sorted { $0.id == CGMainDisplayID() && $1.id != CGMainDisplayID() }
    }

    private static func grab(_ display: SCDisplay) async throws -> Monitor {
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let scale = CGFloat(filter.pointPixelScale)
        let c = SCStreamConfiguration()
        c.width = Int((filter.contentRect.width * scale).rounded())
        c.height = Int((filter.contentRect.height * scale).rounded())
        c.captureResolution = .best
        c.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: c)
        return Monitor(id: display.displayID, frame: CGDisplayBounds(display.displayID), scale: scale, image: image)
    }
}
