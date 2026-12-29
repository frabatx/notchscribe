import EngineCore
import Foundation

/// A proposal is untrusted draft content. Only the user's selection creates a registration.
package struct ProjectFields: Codable, Equatable, Sendable {
    package var name = ""
    package var client = ""
    package var keywords = ""
    package var folder = ""

    package init(name: String = "", client: String = "", keywords: String = "", folder: String = "") {
        self.name = name
        self.client = client
        self.keywords = keywords
        self.folder = folder
    }

    // Missing or malformed optional suggestions must not prevent opening the note itself.
    package init(from decoder: Decoder) throws {
        guard let fields = try? decoder.container(keyedBy: CodingKeys.self) else { return }
        name = (try? fields.decode(String.self, forKey: .name)) ?? ""
        client = (try? fields.decode(String.self, forKey: .client)) ?? ""
        keywords = (try? fields.decode(String.self, forKey: .keywords)) ?? ""
        folder = (try? fields.decode(String.self, forKey: .folder)) ?? ""
    }

    func project() throws -> ProjectMap.Project {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !name.contains(","), !name.contains("/"), !name.contains("\\"), name != ".", name != "..",
              cleanVaultPath(name) == name else { throw ProjectIssue("Enter a project name without commas or path separators.") }
        for field in [name, client, keywords] {
            guard field.rangeOfCharacter(from: .newlines.union(.controlCharacters)) == nil,
                  !field.contains("(to confirm)"), !field.contains("(da confermare)") else {
                throw ProjectIssue("Use a single line of confirmed text for each field.")
            }
        }
        var result = ProjectMap.Project(name: name)
        result.client = client.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: ", ")
        result.tag = name.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: "-")
        guard !result.tag.isEmpty else { throw ProjectIssue("Include a letter or number in the project name.") }
        var words = Set<String>()
        result.words = ([name] + keywords.components(separatedBy: ",")).compactMap {
            let word = $0.trimmingCharacters(in: .whitespaces)
            return !word.isEmpty && words.insert(word.lowercased()).inserted ? word : nil
        }
        return result
    }
}

package struct ProjectIssue: LocalizedError {
    let message: String
    package init(_ message: String) { self.message = message }
    package var errorDescription: String? { message }
}

/// All paths in the map are relative to the selected notes folder. A registration stays in
/// memory until Save, so a draft written by an assistant can never authorize a map edit.
package struct ProjectRegistration: Equatable, Sendable {
    enum Location: Equatable { case local(String), notion(String) }
    let location: Location
    package let project: ProjectMap.Project
    package var fields: ProjectFields {
        ProjectFields(name: project.name, client: project.client, keywords: project.words.dropFirst().joined(separator: ", "),
                      folder: project.vaultFolders.first ?? "")
    }
    package var destination: String { project.noteFolder ?? project.name }
    package var isNotion: Bool { if case .notion = location { return true }; return false }

    package static func local(_ fields: ProjectFields, in vault: URL, map: ProjectMap) throws -> Self {
        var project = try fields.project()
        let root = try checkedFolder(fields.folder, in: vault)
        guard !map.projects.contains(where: {
            $0.name.caseInsensitiveCompare(project.name) == .orderedSame || $0.tag.caseInsensitiveCompare(project.tag) == .orderedSame
        }) else { throw ProjectIssue("This project or tag already exists. Choose it in Projects.") }
        let reserved = map.projects.flatMap(\.vaultFolders) + map.projects.compactMap(\.noteFolder)
        guard !reserved.contains(where: { $0.caseInsensitiveCompare(root) == .orderedSame })
        else { throw ProjectIssue("This folder already belongs to a project. Choose it in Projects.") }

        let directory = vault.appendingPathComponent(root)
        let children = FileManager.default.fileExists(atPath: directory.path)
            ? try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey],
                                                           options: [.skipsHiddenFiles]) : []
        let folders = children.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(\.lastPathComponent).sorted()
        let existing = folders.first { name in
            let simple = name.lowercased().replacingOccurrences(of: #"^\d+\s*[-_]\s*"#, with: "", options: .regularExpression)
            return ["notes", "note", "calls", "call", "meetings", "riunioni"].contains(simple)
        }
        let notesAtRoot = children.contains { $0.lastPathComponent.range(of: #"^\d{4}-\d{2}-\d{2} - .+\.md$"#,
                                                                      options: .regularExpression) != nil }
        project.vaultFolders = [root]
        project.notesSubfolder = existing ?? (notesAtRoot ? nil : "Notes")
        if let folder = project.noteFolder {
            _ = try checkedFolder(folder, in: vault)
            guard !reserved.contains(where: { $0.caseInsensitiveCompare(folder) == .orderedSame })
            else { throw ProjectIssue("The notes folder already belongs to another project.") }
        }
        _ = try checkedFolder(root + "/" + transcriptionsFolderName, in: vault, transcript: true)
        return Self(location: .local(vault.standardizedFileURL.path), project: project)
    }

    static func checkedFolder(_ input: String, in vault: URL, transcript: Bool = false) throws -> String {
        var path = input.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\", with: "/")
        // Pasted directory paths can end with a separator. Never strip a leading
        // separator or resolve '..' here: absolute paths and traversal must fail.
        while path.hasSuffix("/") { path.removeLast() }
        let parts = path.components(separatedBy: "/")
        guard !path.isEmpty, cleanVaultPath(path) == path, !path.hasPrefix("~"),
              !path.contains("(to confirm)"), !path.contains("(da confermare)"),
              path.rangeOfCharacter(from: .newlines.union(.controlCharacters)) == nil else {
            throw ProjectIssue("Enter a relative path inside the notes folder, for example Work/Atlas.")
        }
        var url = vault
        for part in parts {
            guard !part.hasPrefix("."), !part.hasSuffix("."), part.rangeOfCharacter(from: CharacterSet(charactersIn: ",:*?\"<>|")) == nil,
                  part.range(of: #"(?i)^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\..*)?$"#, options: .regularExpression) == nil,
                  transcript || part.caseInsensitiveCompare(transcriptionsFolderName) != .orderedSame
            else { throw ProjectIssue("Choose a portable folder name outside hidden and transcript folders.") }
            url.appendPathComponent(part)
            do {
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                    throw ProjectIssue("The path contains a file or symbolic link. Choose a folder inside your notes.")
                }
            } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile { continue }
        }
        return path
    }

    package static func notion(_ fields: ProjectFields, database: String?, existing: [String], schema: NotionSchema?) throws -> Self {
        guard let database, let schema, schema.supportsProjectRegistration else {
            throw ProjectIssue("Choose a Notion database with a Project relation or select field in Settings → Notes.")
        }
        let project = try fields.project()
        guard !existing.contains(where: { $0.caseInsensitiveCompare(project.name) == .orderedSame }) else {
            throw ProjectIssue("This project already exists. Select it from the Project menu.")
        }
        return Self(location: .notion(database), project: project)
    }

    package func checkDestination(_ settings: Settings) throws {
        switch location {
        case .local(let vault) where settings.destination.isFolder && vault == settings.notesFolder.standardizedFileURL.path: return
        case .notion(let id) where settings.destination == .notion && id == settings.notionDataSource: return
        default: throw ProjectIssue("The destination changed. Choose the project again.")
        }
    }
}

extension Settings {
    package mutating func rememberNotionProject(_ registration: ProjectRegistration) {
        guard case .notion(let id) = registration.location else { return }
        var saved = notionProjectHints ?? [:]
        saved[id, default: []].removeAll { $0.name == registration.project.name }
        saved[id, default: []].append(registration.fields)
        notionProjectHints = saved
    }

    package func notionMap(_ map: ProjectMap, available: [String], adding registration: ProjectRegistration? = nil) -> ProjectMap {
        guard destination == .notion else { return map }
        guard let database = notionDataSource else { return ProjectMap(projects: []) }
        let names = Set(available)
        // A vault entry can help identify a known Notion project. It cannot add one to the database.
        var projects = map.projects.filter { names.contains($0.name) }
        var hints = (notionProjectHints?[database] ?? []).filter { names.contains($0.name) }.compactMap { try? $0.project() }
        if let registration, registration.location == .notion(database) { hints.append(registration.project) }
        for project in hints {
            projects.removeAll { $0.name == project.name }
            projects.append(project)
        }
        return ProjectMap(projects: projects)
    }
}
