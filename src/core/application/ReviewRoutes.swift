import EngineCore
import Foundation

/// Only a choice from the review UI can authorize a write. Neither the assistant nor a
/// recording's draft metadata gets to set the root, register a project or copy files.
package struct ReviewChoice: Codable, Sendable {
    package enum Mode: String, Codable { case automatic, recording, obsidian, folder, notion }
    package var mode: Mode = .automatic
    package var root = ""
    package var title = ""
    package var path = ""
    package var project: ProjectFields?
    package var markdown = ""
    package var wish = ""
    package var actions: ReviewTasks?
    package var databaseID: String?

    package init() {}

    package var usesNotion: Bool { mode == .notion }

    static func heading(_ markdown: String) -> String {
        let line = markdown.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("# ") })
        return line.map { String($0.dropFirst(2)).trimmingCharacters(in: .whitespaces) } ?? ""
    }

    var reviewed: String {
        let heading = "# " + title.trimmingCharacters(in: .whitespaces)
        guard let range = markdown.range(of: #"(?m)^# [^\r\n]*"#, options: .regularExpression)
        else { return heading + "\n\n" + markdown }
        return markdown.replacingCharacters(in: range, with: heading)
    }

    func fileName(day: String) throws -> String {
        let value = title.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty, value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
              !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw ProjectIssue("Enter a title and review the note before saving.") }
        if mode == .recording { return "note.md" }
        if mode == .notion { return "page.md" }
        let name = Self.portable(value)
        guard value == name, !name.hasPrefix("."), !name.hasSuffix("."), name.utf8.count <= 190
        else { throw ProjectIssue("Use a shorter title without path separators or special filename characters.") }
        return day + name + ".md"
    }

    static func portable(_ title: String) -> String {
        title.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters))
            .joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ."))
    }
}

package struct ReviewCatalog: Codable, Sendable {
    package struct Project: Codable { package var name, path: String }
    package var mode: ReviewChoice.Mode
    package var root, title, prefix, inbox, path, reason: String
    package var projects: [Project]
    package var folders: [String]
    package var canRegister: Bool
    package var databaseID: String?
}

package struct ReviewReceipt: Codable, Sendable {
    package let markdown, location: String
    package var problems: [String] = []

    static func file(_ package: MeetingPackage) -> URL {
        package.folder.appendingPathComponent("desktop-note.json")
    }

    package static func load(_ package: MeetingPackage) -> Self? {
        guard let data = try? Data(contentsOf: file(package)) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

/// Keep desktop choices outside both the recording package and the stable app's settings.
private struct ReviewHistory: Codable {
    var mode: ReviewChoice.Mode?
    var root: String?
    var folders: [String: FolderChoices] = [:]
    var hints: [String: [ProjectFields]] = [:]

    static func load(_ url: URL) -> Self {
        guard let data = try? Data(contentsOf: url), let history = try? JSONDecoder().decode(Self.self, from: data)
        else { return Self() }
        return history
    }

    func save(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

package struct ReviewRoutes: Sendable {
    let settings: Settings
    let historyURL: URL
    let client: NotionClient?

    package init(settings: Settings, historyURL: URL, client: NotionClient? = nil) {
        self.settings = settings
        self.historyURL = historyURL
        self.client = client
    }

    private func localSettings(_ choice: ReviewChoice) throws -> Settings {
        var local = settings
        local.noteDestination = (choice.mode == .folder ? NoteDestination.folder : .obsidian).rawValue
        if !choice.root.isEmpty && choice.root != local.vaultFolder {
            local.vaultFolder = choice.root
            local.inboxFolder = nil
        }
        let url = local.notesFolder
        guard !local.vaultFolder.isEmpty, (local.vaultFolder as NSString).isAbsolutePath,
              (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        else { throw ProjectIssue("Choose an existing folder for your notes.") }
        return local
    }

    private func notion() async throws -> (settings: Settings, id: String, client: NotionClient, schema: NotionSchema, names: [String]) {
        guard let id = settings.notionDataSource, !id.isEmpty, let client else {
            throw ProjectIssue("Connect a database in Notchscribe Settings → Notes and reopen the preview.")
        }
        let schema = try await client.schema(of: id)
        var names = schema.projects
        if let related = schema.related("progetto") { names = try await client.titles(in: related) }
        var remote = settings
        remote.noteDestination = NoteDestination.notion.rawValue
        let history = ReviewHistory.load(historyURL)
        remote.notionProjectHints = (remote.notionProjectHints ?? [:]).merging(history.hints) { $0 + $1 }
        return (remote, id, client, schema, names)
    }

    private func meetings(_ package: MeetingPackage) -> [String] {
        meetingTitles(fromWindowTitles: (try? package.readInfo())?.meetingWindowTitles ?? [])
    }

    private func prefix(_ package: MeetingPackage) -> String {
        Processing.callDay(of: package).map { $0 + " - " } ?? ""
    }

    package func catalog(for package: MeetingPackage, choice: ReviewChoice) async throws -> ReviewCatalog {
        let history = ReviewHistory.load(historyURL)
        var input = choice
        if input.mode == .automatic {
            // Accessing Keychain or Notion always requires an explicit menu choice.
            input.mode = history.mode ?? (settings.destination == .notion ? .recording :
                settings.destination == .folder ? .folder : .obsidian)
            input.root = history.root ?? ""
            if input.mode == .notion || (try? localSettings(input)) == nil { input.mode = .recording }
        }
        let heading = ReviewChoice.heading(input.markdown)
        let title = input.title.isEmpty ? heading : input.title
        var result = ReviewCatalog(mode: input.mode, root: package.folder.path, title: title.isEmpty ? "Meeting" : title,
            prefix: "", inbox: "", path: "", reason: "", projects: [], folders: [], canRegister: false)
        if input.mode == .recording { return result }
        let map: ProjectMap
        let titles = meetings(package)
        if input.mode == .notion {
            let remote = try await notion()
            result.root = settings.notionDataSourceName ?? "Notion"
            result.databaseID = remote.id
            result.canRegister = remote.schema.supportsProjectRegistration
            result.projects = remote.names.map { .init(name: $0, path: $0) }
            if let last = history.folders["notion:" + remote.id]?.folders(for: titles).first(where: remote.names.contains) {
                result.path = last
                result.reason = "Used for this meeting before"
                return result
            }
            map = remote.settings.notionMap(ProjectMap(projects: remote.names.map {
                var item = ProjectMap.Project(name: $0)
                item.words = [$0]
                return item
            }), available: remote.names)
        } else {
            let local = try localSettings(input)
            let root = local.notesFolder
            result.root = root.path
            result.canRegister = true
            result.title = ReviewChoice.portable(result.title)
            result.prefix = prefix(package)
            if result.title.hasPrefix(result.prefix) { result.title.removeFirst(result.prefix.count) }
            result.inbox = (try? ProjectRegistration.checkedFolder(local.noteInbox, in: root)) ?? local.notesLanguage.defaultInbox
            map = ProjectMap.load(vault: root) ?? ProjectMap(projects: [])
            result.projects = map.projects.compactMap { project in
                guard let path = project.noteFolder, (try? ProjectRegistration.checkedFolder(path, in: root)) != nil
                else { return nil }
                return .init(name: project.name, path: path)
            }
            if let last = history.folders[root.path]?.folders(for: titles, in: root, day: Processing.callDay(of: package))
                .first(where: { (try? ProjectRegistration.checkedFolder($0, in: root)) != nil }) {
                result.path = last
                result.reason = "Used for this meeting before"
            }
        }
        let lines = TranscriptLine.reviewLines(from: package)
        let match = map.guess(title: ([title] + titles).joined(separator: " "), people: lines.map(\.speaker),
                              text: input.markdown + "\n" + lines.map(\.text).joined(separator: "\n"))
        if result.path.isEmpty {
            if let project = result.projects.first(where: { $0.name == match?.project.name }) {
                result.path = project.path
                result.reason = "Suggested from the meeting · " + project.name
            } else { result.path = result.inbox }
        }
        if input.mode != .notion {
            let root = URL(fileURLWithPath: result.root)
            // Share only the selected project's subtree with the optional routing request.
            let folder = input.path.isEmpty ? result.path : (try? ProjectRegistration.checkedFolder(input.path, in: root)) ?? ""
            if let base = map.project(ofNote: folder + "/note.md")?.vaultFolders.first,
               (try? ProjectRegistration.checkedFolder(base, in: root)) != nil {
                result.folders = folderTree(in: root, under: base, limit: 60)
            }
        }
        return result
    }
}

extension ReviewRoutes {

    /// Show the resolved notes folder before a registration, including existing layouts.
    package func plan(_ choice: ReviewChoice) async throws -> String {
        guard let fields = choice.project else { throw ProjectIssue("Enter a project first.") }
        if choice.usesNotion {
            let remote = try await notion()
            return try ProjectRegistration.notion(fields, database: remote.id, existing: remote.names,
                                                  schema: remote.schema).destination
        }
        let local = try localSettings(choice)
        let map = ProjectMap.load(vault: local.notesFolder) ?? ProjectMap(projects: [])
        return try ProjectRegistration.local(fields, in: local.notesFolder, map: map).destination
    }

    package func approve(in package: MeetingPackage, choice: ReviewChoice) async throws -> ReviewReceipt {
        guard NoteDraft.load(from: package) != nil, !NoteDraft.hasDecision(in: package),
              !FileManager.default.fileExists(atPath: ReviewReceipt.file(package).path),
              !FileManager.default.fileExists(atPath: package.folder.appendingPathComponent("note.md").path)
        else { throw ProjectIssue("Reopen the recording to check its saved note.") }
        let file = try choice.fileName(day: prefix(package))
        let actions = try choice.actions?.validated(tag: choice.taskTag(), settings: settings)
        var draft = NoteDraft(markdown: choice.reviewed, target: file, images: [],
                              draftURL: package.folder.appendingPathComponent("nota-bozza.md"))
        let url: URL
        var problems: [String] = []
        var history = ReviewHistory.load(historyURL)
        switch choice.mode {
        case .automatic: throw ProjectIssue("Choose a destination first.")
        case .recording:
            guard choice.project == nil else { throw ProjectIssue("Choose a project destination first.") }
            try NoteDraft.approveReview(in: package, markdown: draft.markdown)
            url = package.folder.appendingPathComponent(file)
            history.mode = .recording
            history.root = nil
        case .obsidian, .folder:
            let local = try localSettings(choice)
            let root = local.notesFolder
            let map = ProjectMap.load(vault: root) ?? ProjectMap(projects: [])
            let folder = choice.path.isEmpty ? "" : try ProjectRegistration.checkedFolder(choice.path, in: root)
            draft.registration = try choice.project.map { try ProjectRegistration.local($0, in: root, map: map) }
            if let registration = draft.registration {
                guard registration.destination == folder else {
                    throw ProjectIssue("The project folder changed. Review it again.")
                }
            } else {
                if !folder.isEmpty { draft.target = folder + "/" + file }
                _ = try ProjectRegistration.checkedFolder(transcriptionsFolder(forNote: draft.target, map: map),
                                                           in: root, transcript: true)
            }
            url = try draft.saveLocally(in: package, settings: local, projectMap: map).note
            history.mode = choice.mode
            history.root = root.path
            history.folders[root.path, default: FolderChoices()].record(
                meetings: meetings(package), folder: draft.routed.folder, date: Processing.callDay(of: package) ?? "")
        case .notion:
            guard let database = choice.databaseID, !database.isEmpty, database == settings.notionDataSource,
                  choice.root == (settings.notionDataSourceName ?? "Notion") else {
                throw ProjectIssue("The database changed. Choose Notion again.")
            }
            let remote = try await notion()
            if let fields = choice.project {
                draft.registration = try ProjectRegistration.notion(fields, database: remote.id,
                    existing: remote.names, schema: remote.schema)
                guard draft.registration?.destination == choice.path else { throw ProjectIssue("Review the project again.") }
            } else if !choice.path.isEmpty && !remote.names.contains(choice.path) {
                throw ProjectIssue("Choose an existing Notion project or register a new one.")
            }
            let map = remote.settings.notionMap(ProjectMap(projects: []), available: remote.names,
                                               adding: draft.registration)
            let saved = try await saveCallNoteToNotion(draft.callNote, recording: package, client: remote.client,
                dataSource: remote.id, map: map, recorder: settings.recorderName, language: settings.notesLanguage,
                registeringProject: draft.registration != nil,
                reviewed: (choice.title.trimmingCharacters(in: .whitespaces), choice.path))
            url = saved.url
            problems = saved.problems
            // A different note may have been saved while the network request was running.
            history = ReviewHistory.load(historyURL)
            if !choice.path.isEmpty {
                history.folders["notion:" + remote.id, default: FolderChoices()].record(
                    meetings: meetings(package), folder: choice.path, date: Processing.callDay(of: package) ?? "")
            }
            if let registration = draft.registration {
                history.hints[remote.id, default: []].removeAll { $0.name == registration.project.name }
                history.hints[remote.id, default: []].append(registration.fields)
            }
        }
        NoteDraft.decide(in: package, savedAs: url)
        if let actions { problems += actions.apply(draft: draft, url: url, choice: choice, settings: settings) }
        do { try history.save(historyURL) }
        catch { problems.append("Could not remember the destination for next time.") }
        var receipt = ReviewReceipt(markdown: draft.markdown, location: url.isFileURL ? url.path : url.absoluteString,
                                    problems: problems)
        // From here the note already exists. Never turn a receipt failure into a second publish.
        do { try JSONEncoder().encode(receipt).write(to: ReviewReceipt.file(package), options: .withoutOverwriting) }
        catch { receipt.problems.append("Could not store the saved location in this recording.") }
        return receipt
    }
}
