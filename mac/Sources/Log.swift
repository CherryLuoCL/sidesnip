import Foundation

/// ~/Library/Logs/Sidesnip; error.log is created only when something goes wrong.
enum Log {
    static let folder = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/Sidesnip")
    private static let queue = DispatchQueue(label: "Sidesnip.Log")

    static func write(_ text: String) {
        let file = folder.appendingPathComponent("error.log")
        let line = "\(Date().formatted(.iso8601)) \(text)\n"
        queue.async {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let h = try? FileHandle(forWritingTo: file) {
                defer { try? h.close() }
                _ = try? h.seekToEnd()
                try? h.write(contentsOf: Data(line.utf8))
            } else {
                try? Data(line.utf8).write(to: file)
            }
        }
    }
}
