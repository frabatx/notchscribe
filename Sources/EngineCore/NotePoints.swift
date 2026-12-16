import Foundation

/// The panel can show a different recording while an earlier note is in the queue.
/// Keep the text and its destination together so retrying the earlier note is safe.
package struct NotePoints {
    private let folder: URL?
    package var text: String

    package init(folder: URL? = nil) {
        self.folder = folder
        text = ""
    }

    package init(loading folder: URL) {
        self.folder = folder
        text = (try? String(contentsOf: Self.file(in: folder), encoding: .utf8)) ?? ""
    }

    private static func file(in folder: URL) -> URL {
        folder.appendingPathComponent("punti.md")
    }

    package func save(for recording: URL) throws {
        guard let folder, MeetingPackage.sameFolder(folder, recording) else { return }
        let points = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = Self.file(in: folder)
        if points.isEmpty {
            do {
                try FileManager.default.removeItem(at: url)
            } catch CocoaError.fileNoSuchFile {}
        } else {
            try points.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
