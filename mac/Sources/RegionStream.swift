import AppKit
import ScreenCaptureKit

/// Delivers every change of one part of a display at its refresh rate, without Sidesnip's own windows.
final class RegionStream: NSObject, SCStreamOutput, SCStreamDelegate {
    private let joiner: Joiner
    private let queue = DispatchQueue(label: "Sidesnip grab", qos: .userInteractive)
    private var stream: SCStream?
    #if WEBTEST
    static var only: pid_t = 0
    #endif
    var onStop: (Error) -> Void = { _ in }           // on the main queue, when the system ends the stream

    init(joiner: Joiner) { self.joiner = joiner }

    /// `region` in global points; it must lie on whole pixels of this display.
    func start(display id: CGDirectDisplayID, region: CGRect) async throws {
        // Windows that were only just opened are not in the list of visible ones yet, so ask for all, and again if need be.
        var display: SCDisplay?, me: [SCRunningApplication] = []
        for _ in 0..<20 {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            display = content.displays.first { $0.displayID == id }
            me = content.applications.filter { $0.processID == getpid() }        // the whole program, so windows opened later stay out as well
            if !me.isEmpty { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        guard let display else { throw ScreenGrabber.Failure(errorDescription: "找不到选区所在的显示器") }
        guard !me.isEmpty else { throw ScreenGrabber.Failure(errorDescription: "无法把 Sidesnip 自己的窗口排除在外") }
        let c = SCStreamConfiguration(), frame = CGDisplayBounds(id)
        c.sourceRect = region.offsetBy(dx: -frame.minX, dy: -frame.minY)
        c.width = joiner.W
        c.height = joiner.H
        c.captureResolution = .best
        c.pixelFormat = kCVPixelFormatType_32BGRA
        c.minimumFrameInterval = .zero               // as fast as the display
        c.queueDepth = 8
        c.showsCursor = false
        var filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
        #if WEBTEST                                  // only the test browser: nothing else on the screen gets into a test picture
        let all = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        filter = SCContentFilter(display: display, including: all.windows.filter { $0.owningApplication?.processID == Self.only })
        #endif
        let s = SCStream(filter: filter, configuration: c, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        stream = s
        try await s.startCapture()
    }

    func stop() async {
        try? await stream?.stopCapture()
        stream = nil
        queue.sync {}                                // the last frame is through
    }

    func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let image = b.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              CVPixelBufferGetWidth(image) == joiner.W, CVPixelBufferGetHeight(image) == joiner.H else { return }
        // No buffer free: joining is far behind. Waiting longer would only make the system drop frames as well.
        guard let f = joiner.take() else { return }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        let from = CVPixelBufferGetBaseAddress(image)!, stride = CVPixelBufferGetBytesPerRow(image), row = joiner.W * 4
        if stride == row { memcpy(f.p, from, row * joiner.H) }
        else { for r in 0..<joiner.H { memcpy(f.p + r * joiner.W, from + r * stride, row) } }
        CVPixelBufferUnlockBaseAddress(image, .readOnly)
        joiner.offer(f)
    }

    func stream(_ s: SCStream, didStopWithError e: Error) { DispatchQueue.main.async { [self] in onStop(e) } }
}
