import EngineCore
import Foundation

extension ProjectRegistration {
    /// Append to the user's existing map without reformatting their notes, comments or custom fields.
    /// Recheck the latest disk version at save time. Restore only our own edits if the note fails.
    package func withRegisteredProject<T>(in vault: URL, save: (ProjectMap) throws -> T) throws -> T {
        let files = FileManager.default
        let url = ProjectMap.noteURL(vault: vault)
        let previous = try Self.mapData(url)
        guard let text = String(data: previous ?? Data(), encoding: .utf8) else {
            throw ProjectIssue("The project map isn't readable UTF-8. It was left unchanged.")
        }
        let current = ProjectMap.parse(text)
        let checked = try Self.local(fields, in: vault, map: current)
        guard checked == self, let folder = project.vaultFolders.first else {
            throw ProjectIssue("The project folder changed. Review it again before saving.")
        }
        let italian = url.lastPathComponent == ProjectMap.italianNoteName
        var lines = ["## " + project.name]
        if !project.client.isEmpty { lines.append((italian ? "- cliente: " : "- client: ") + project.client) }
        lines.append((italian ? "- etichetta: " : "- tag: ") + project.tag)
        lines.append((italian ? "- parole: " : "- keywords: ") + project.words.joined(separator: ", "))
        lines.append("- vault: " + folder)
        if let subfolder = project.notesSubfolder {
            lines.append((italian ? "- cartella note: " : "- notes folder: ") + subfolder)
        }
        let newline = text.contains("\r\n") ? "\r\n" : "\n"
        let addition = (text.isEmpty ? "" : newline + newline) + lines.joined(separator: newline) + newline
        let map = ProjectMap.parse(text + addition)
        guard map.projects.last == project else { throw ProjectIssue("Check the project name, client and keywords.") }
        let updated = (previous ?? Data()) + Data(addition.utf8)
        let paths = [destination, folder + "/" + transcriptionsFolderName]
        var made: [URL] = []
        do {
            try files.createDirectory(at: vault, withIntermediateDirectories: true)
            for path in paths {
                var parent = vault
                for component in path.split(separator: "/") {
                    parent.appendPathComponent(String(component))
                    if !files.fileExists(atPath: parent.path) {
                        try files.createDirectory(at: parent, withIntermediateDirectories: false)
                        made.append(parent)
                    }
                }
            }
            guard ProjectMap.noteURL(vault: vault).path == url.path, try Self.mapData(url) == previous else {
                throw ProjectIssue("The project map has changed. Check the project and try again.")
            }
            try updated.write(to: url, options: previous == nil ? .withoutOverwriting : .atomic)
            do {
                return try save(map)
            } catch {
                if try Self.mapData(url) == updated {
                    if let previous { try previous.write(to: url, options: .atomic) }
                    else { try files.removeItem(at: url) }
                }
                throw error
            }
        } catch {
            for directory in made.reversed() where (try? files.contentsOfDirectory(atPath: directory.path))?.isEmpty == true {
                try? files.removeItem(at: directory)
            }
            throw error
        }
    }

    private static func mapData(_ url: URL) throws -> Data? {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                throw ProjectIssue("The project map must be a regular Markdown file.")
            }
            return try Data(contentsOf: url)
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile { return nil }
    }
}
