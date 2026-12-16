import EngineCore
import Foundation

/// A store belongs to one workspace. A recovery in another workspace cannot consume its notice.
@MainActor
package final class SettingsStore {
    private let folders: UserFolders
    private let log: (String) -> Void
    package var folder: URL { folders.support }
    package var fileURL: URL { folders.settings }
    package var folderChoicesURL: URL { folder.appendingPathComponent("cartelle-note.json") }

    package init(folders: UserFolders, log: @escaping (String) -> Void) {
        self.folders = folders
        self.log = log
    }

    /// No settings file at launch: a new installation (the guide opens by itself)
    package private(set) var firstRun = false

    /// The settings file that could not be read, kept aside before the defaults took its place: the app says so once
    private var brokenCopy: URL?

    /// The copy of an unreadable settings file made by the last `load`, if not said yet.
    package func takeBrokenCopy() -> URL? {
        defer { brokenCopy = nil }
        return brokenCopy
    }

    package func load() -> Settings {
        if let data = try? Data(contentsOf: fileURL), var settings = try? JSONDecoder().decode(Settings.self, from: data) {
            if settings.renameItalianPresets() { save(settings) }
            return settings
        }
        let exists = FileManager.default.fileExists(atPath: fileURL.path)
        firstRun = !exists
        let settings = Settings.defaults(in: folders)
        if exists {
            // Edited by hand with a mistake (a wrong type, a missing comma): kept aside with its presets and choices,
            // to be fixed and put back, instead of the defaults being written over it
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd-HHmmss"
            let copy = folder.appendingPathComponent("settings.json.broken-\(formatter.string(from: Date()))")
            do {
                try FileManager.default.moveItem(at: fileURL, to: copy)
                brokenCopy = copy
                log("settings: \(fileURL.path) can't be read, kept as \(copy.lastPathComponent); using the defaults")
            } catch {
                log("settings: \(fileURL.path) can't be read nor kept aside (\(error.localizedDescription)): "
                    + "left as it is, using the defaults")
                return settings
            }
        }
        save(settings)
        return settings
    }

    package func save(_ settings: Settings) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(settings).write(to: fileURL, options: .atomic)
    }
}
