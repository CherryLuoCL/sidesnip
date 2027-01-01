import AppKit
import UniformTypeIdentifiers

enum Saver {
    static func defaultName(_ d: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd_HHmmss"
        return "截图_" + f.string(from: d)
    }

    static func write(_ shot: Shot, to url: URL) throws {
        let type: UTType = switch url.pathExtension.lowercased() { case "jpg", "jpeg": .jpeg; case "bmp": .bmp; default: .png }
        guard let image = Clipboard.opaque(shot.image), let data = Clipboard.encode(image, as: type, scale: shot.scale) else {
            throw ScreenGrabber.Failure(errorDescription: "图片编码失败")
        }
        try data.write(to: url, options: .atomic)
    }

    /// Asks where to save. False when cancelled or failed, so the caller can go on editing.
    static func ask(_ shot: Shot) -> Bool {
        let p = NSSavePanel()
        p.title = "保存截图"
        p.nameFieldStringValue = defaultName()
        p.allowedContentTypes = [.png, .jpeg, .bmp]
        if #available(macOS 15.0, *) { p.showsContentTypes = true }
        p.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
        p.canCreateDirectories = true
        p.level = .modalPanel
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        NSApp.activate()
        guard p.runModal() == .OK, let url = p.url else { return false }
        do { try write(shot, to: url); return true } catch {
            Log.write("保存失败：\(error)")
            let a = NSAlert()
            a.messageText = "保存失败"
            a.informativeText = error.localizedDescription
            a.window.level = .modalPanel
            a.runModal()
            return false
        }
    }
}
