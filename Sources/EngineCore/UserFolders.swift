import Foundation

/// Resolve system locations once per operation. An isolated workspace can provide all
/// four directories without changing the environment or the process's home folder.
package struct UserFolders: Sendable {
    package let home: URL
    package let support: URL
    package let recordings: URL
    package let documents: URL
    package let tasksOverride: URL?
    package let voices: URL

    package init(home: URL, applicationSupport: URL, recordings: URL, documents: URL,
                 environment: [String: String] = [:]) {
        self.home = home
        self.recordings = recordings
        self.documents = documents
        support = applicationSupport.appendingPathComponent("notchscribe")
        obsidianList = applicationSupport.appendingPathComponent("obsidian/obsidian.json")
        func override(_ key: String) -> URL? {
            guard let path = environment[key], !path.isEmpty else { return nil }
            return URL(fileURLWithPath: path)
        }
        tasksOverride = override("NOTCHSCRIBE_TASKS")
        voices = override("NOTCHSCRIBE_VOICES") ?? support.appendingPathComponent("voci.json")
    }

    package static var current: UserFolders {
        let files = FileManager.default
        let home = files.homeDirectoryForCurrentUser
        func directory(_ key: FileManager.SearchPathDirectory, fallback: String) -> URL {
            files.urls(for: key, in: .userDomainMask).first ?? home.appendingPathComponent(fallback)
        }
        return UserFolders(
            home: home, applicationSupport: directory(.applicationSupportDirectory, fallback: ".local/share"),
            recordings: directory(.moviesDirectory, fallback: "Movies"),
            documents: directory(.documentDirectory, fallback: "Documents"),
            environment: ProcessInfo.processInfo.environment)
    }

    package let obsidianList: URL
    package var settings: URL { support.appendingPathComponent("settings.json") }
    package var notes: URL {
        ObsidianVault.all(from: obsidianList).first.map { URL(fileURLWithPath: $0.path) }
            ?? documents.appendingPathComponent("Note")
    }

    package var tasks: URL {
        if let tasksOverride { return tasksOverride }
        let italian = home.appendingPathComponent("Compiti")
        let standard = home.appendingPathComponent("Tasks")
        if FileManager.default.fileExists(atPath: italian.appendingPathComponent("backlog").path),
           !FileManager.default.fileExists(atPath: standard.appendingPathComponent("backlog").path) {
            return italian
        }
        return standard
    }

    package func location(_ path: String) -> URL {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home.appendingPathComponent(String(path.dropFirst(2))) }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    }

    package func displayPath(_ url: URL) -> String {
        if url.standardizedFileURL.path == home.standardizedFileURL.path { return "~" }
        return relativeFilePath(url, in: home).map { "~/" + $0 } ?? url.path
    }
}

public var notchscribeSupportFolder: URL { UserFolders.current.support }

/// Compare native file components first. Only the relative path used in Markdown
/// and note metadata uses slash separators. The root itself is not a file below it.
package func relativeFilePath(_ file: URL, in root: URL) -> String? {
    guard file.isFileURL, root.isFileURL else { return nil }
    let base = root.standardizedFileURL.pathComponents
    let path = file.standardizedFileURL.pathComponents
    guard !base.isEmpty, path.count > base.count, path.starts(with: base) else { return nil }
    return path.dropFirst(base.count).joined(separator: "/")
}
