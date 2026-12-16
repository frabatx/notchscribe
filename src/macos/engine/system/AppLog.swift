import Foundation

/// A plain log file at ~/Library/Logs/notchscribe.log, readable with Console or any editor.
package enum AppLog {
    package static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/notchscribe.log")

    package static func write(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}
