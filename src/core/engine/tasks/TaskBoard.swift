import Foundation

/// A task on the board: one Markdown file in Backlog.md's format (`backlog/tasks/task-12 - Title.md`), so the
/// Backlog.md command, its web board and its connector for Claude can read the same files.
public struct BoardTask: Equatable, Identifiable, Sendable {
    /// "TASK-12"
    public var id: String
    public var title: String
    /// The column: one of `TaskBoard.statuses`
    public var status: String
    /// Who has to do it, as names ("Piero Galassi Righi"; Backlog.md writes "@Piero Galassi Righi")
    public var assignees: [String]
    /// The projects, as the map's tags ("acme-reg")
    public var labels: [String]
    /// "yyyy-MM-dd HH:mm"
    public var created: String
    public var updated: String?
    /// "yyyy-MM-dd"
    public var due: String?
    /// "high", "medium" or "low"
    public var priority: String?
    /// Where it comes from: the note of the call (obsidian://…), a file, a link
    public var references: [String]
    public var description: String
    /// Fields of the file this app does not use, kept as they are (Backlog.md knows more)
    public var otherFields: [String] = []
    /// What comes before the description in the file (a section written by hand between the header and
    /// "## Description", or the whole text of a file without that section), kept as it is and written back before it
    public var preamble = ""
    /// What follows the description in the file, kept as it is
    public var rest = ""
    /// The file's name in backlog/tasks; empty until written
    public var fileName = ""

    public init(
        id: String = "", title: String, status: String = TaskBoard.statuses[0], assignees: [String] = [],
        labels: [String] = [], created: String = "", due: String? = nil, priority: String? = nil,
        references: [String] = [], description: String = ""
    ) {
        self.id = id
        self.title = title
        // A column named in Italian (a board made before, a skill that still says «Fatto») is its English twin
        self.status = BoardStatus.english(status)
        self.assignees = assignees
        self.labels = labels
        self.created = created
        self.due = due
        self.priority = priority
        self.references = references
        self.description = description
    }

    public var number: Int { Int(id.split(separator: "-").last ?? "") ?? 0 }
    public var isDone: Bool { BoardStatus.english(status) == BoardStatus.done }

    public func isAssigned(to person: String) -> Bool {
        assignees.contains { sameName($0, person) }
    }

    /// Late on `today` (yyyy-MM-dd): the due date has passed and it is not done.
    public func isLate(today: String) -> Bool {
        guard let due, !isDone else { return false }
        return due < today
    }

    /// Done, with why at the end of the description ("Closed on 21/11/2026: settled in the call with Piero"; "Chiuso
    /// il 21/11/2026: …" with the notes in Italian), so the reason stays in the app's card and in Backlog.md; the note
    /// it was closed in goes among the references.
    public mutating func close(reason: String?, note: String? = nil, on date: Date = Date(), language: NoteLanguage = .english) {
        status = TaskBoard.statuses.last!
        if let reason = reason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
            let formatter = DateFormatter()
            formatter.dateFormat = "dd/MM/yyyy"
            let line = "\(language.taskClosedOn)\(formatter.string(from: date)): \(reason)"
            let text = description.trimmingCharacters(in: .whitespacesAndNewlines)
            description = text.isEmpty ? line : text + "\n\n" + line
        }
        if let note {
            let link = Self.noteLink(note)
            if !references.contains(link) { references.append(link) }
        }
    }

    /// The Obsidian link of a note file, as the references hold it.
    public static func noteLink(_ path: String) -> String {
        noteLink(URL(fileURLWithPath: path), obsidian: true).absoluteString
    }

    public static func noteLink(_ note: URL, obsidian: Bool) -> URL {
        guard obsidian, note.isFileURL else { return note }
        var link = URLComponents(string: "obsidian://open")!
        link.queryItems = [URLQueryItem(name: "path", value: note.path)]
        return link.url ?? note
    }

    /// The file behind a reference: the path of an Obsidian link, a file path as it is, nil for a web link.
    public static func notePath(_ reference: String) -> String? {
        if (reference as NSString).isAbsolutePath { return reference }
        if reference.hasPrefix("file:"), let url = URL(string: reference), url.isFileURL { return url.path }
        guard reference.hasPrefix("obsidian://"), let components = URLComponents(string: reference) else { return nil }
        return components.queryItems?.first { $0.name == "path" }?.value
    }
}

/// A task as `tasks --json` gives it: for Claude and Codex going through the board (the clean-up of the /todo skill).
public struct TaskSummary: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var status: String
    public var assignees: [String]
    public var labels: [String]
    public var created: String
    public var updated: String?
    public var due: String?
    public var priority: String?
    /// The notes it comes from, as file paths
    public var notes: [String]
    /// The other references (web links)
    public var links: [String]
    public var description: String

    public init(_ task: BoardTask) {
        id = task.id
        title = task.title
        status = task.status
        assignees = task.assignees
        labels = task.labels
        created = task.created
        updated = task.updated
        due = task.due
        priority = task.priority
        notes = task.references.compactMap(BoardTask.notePath)
        links = task.references.filter { BoardTask.notePath($0) == nil }
        description = task.description
    }

    public static func json(_ tasks: [BoardTask]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = (try? encoder.encode(tasks.map(TaskSummary.init))) ?? Data("[]".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}

/// The task board: a folder with Backlog.md's layout, by default `~/Tasks`, outside the vault (Obsidian keeps
/// the notes, the board the things to do). No server and no git: plain files, for this app, Claude and Backlog.md.
public struct TaskBoard: Sendable {
    /// The columns, as Backlog.md names them (the Italian ones of the boards made before are read as these)
    public static let statuses = BoardStatus.all

    public let folder: URL

    public init(folder: URL = TaskBoard.defaultFolder) {
        self.folder = folder
    }

    /// `~/Tasks` (`~/Compiti` where that is the board already there), or `$NOTCHSCRIBE_TASKS` (for trying things out).
    public static var defaultFolder: URL { UserFolders.current.tasks }

    var backlog: URL { folder.appendingPathComponent("backlog") }
    public var tasksFolder: URL { backlog.appendingPathComponent("tasks") }

    /// Creates the folders and Backlog.md's config.yml (the columns, the projects) the first time.
    public func prepare(labels: [String] = []) throws {
        try FileManager.default.createDirectory(at: tasksFolder, withIntermediateDirectories: true)
        let config = backlog.appendingPathComponent("config.yml")
        guard !FileManager.default.fileExists(atPath: config.path) else { return }
        let list = { (values: [String]) in "[" + values.map { "\"\($0)\"" }.joined(separator: ", ") + "]" }
        let text = """
            project_name: "Tasks"
            default_status: "\(Self.statuses[0])"
            statuses: \(list(Self.statuses))
            labels: \(list(labels))
            date_format: yyyy-mm-dd hh:mm
            max_column_width: 20
            auto_open_browser: true
            default_port: 6420
            remote_operations: false
            auto_commit: false
            filesystem_only: true
            bypass_git_hooks: false
            check_active_branches: false
            active_branch_days: 30
            task_prefix: "task"

            """
        try text.write(to: config, atomically: true, encoding: .utf8)
    }

    /// Every task on the board, by number.
    public func load() -> [BoardTask] {
        let files = (try? FileManager.default.contentsOfDirectory(at: tasksFolder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "md" }.compactMap { url in
            guard let text = try? String(contentsOf: url, encoding: .utf8), var task = Self.parse(text) else { return nil }
            task.fileName = url.lastPathComponent
            return task
        }
        .sorted { $0.number < $1.number }
    }

    /// Every task on the board, or why the board can't be read: for the evening check, which must not take a folder
    /// it can't open, or a task file it can't read, for "nothing open". A board never made (no tasks folder) is empty;
    /// a file that is not a task (not text, no frontmatter) is skipped, as in `load()`.
    public func loadChecked() throws -> [BoardTask] {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: tasksFolder, includingPropertiesForKeys: nil)
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return []
        }
        var tasks: [BoardTask] = []
        for url in files where url.pathExtension == "md" {
            let data = try Data(contentsOf: url)
            guard let text = String(data: data, encoding: .utf8), var task = Self.parse(text) else { continue }
            task.fileName = url.lastPathComponent
            tasks.append(task)
        }
        return tasks.sorted { $0.number < $1.number }
    }

    /// Puts a new task on the board with the next number and today's date.
    @discardableResult
    public func add(_ task: BoardTask, now: Date = Date()) throws -> BoardTask {
        try prepare()
        var task = task
        let next = (try loadChecked().map(\.number).max() ?? 0) + 1
        task.id = "TASK-\(next)"
        if task.created.isEmpty { task.created = Self.stamp(now) }
        if !Self.statuses.contains(task.status) { task.status = Self.statuses[0] }
        task.fileName = "task-\(next) - \(Self.fileTitle(task.title)).md"
        try Data(Self.serialize(task).utf8).write(to: tasksFolder.appendingPathComponent(task.fileName), options: .withoutOverwriting)
        return task
    }

    /// Writes a changed task back into its file, with the time of the change.
    public func save(_ task: BoardTask, now: Date = Date()) throws {
        guard !task.fileName.isEmpty else {
            try add(task, now: now)
            return
        }
        var task = task
        task.updated = Self.stamp(now)
        try Self.serialize(task).write(to: tasksFolder.appendingPathComponent(task.fileName), atomically: true, encoding: .utf8)
    }

    /// The task with that id ("TASK-12", "task-12" or "12").
    public func find(_ id: String) -> BoardTask? {
        let number = Int(id.split(separator: "-").last ?? Substring(id))
        return load().first { $0.number == number }
    }

    // MARK: - The file

    public static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    /// "Mandare a Piero lo schema: ingestion" → "Mandare-a-Piero-lo-schema-ingestion", as Backlog.md names files.
    static func fileTitle(_ title: String) -> String {
        let kept = title.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? Character($0) : " " }
        let words = String(kept).split(separator: " ")
        return String(words.joined(separator: "-").prefix(80))
    }

    public static func serialize(_ task: BoardTask) -> String {
        var lines = ["---", "id: \(task.id)", "title: \(quoted(task.title))", "status: \(quoted(task.status))"]
        lines += list("assignee", task.assignees.map { "@" + $0 })
        lines.append("created_date: \(quoted(task.created))")
        if let updated = task.updated { lines.append("updated_date: \(quoted(updated))") }
        if let due = task.due { lines.append("due_date: \(quoted(due))") }
        lines += list("labels", task.labels)
        lines.append("dependencies: []")
        if !task.references.isEmpty { lines += list("references", task.references) }
        if let priority = task.priority { lines.append("priority: \(priority)") }
        lines += task.otherFields
        lines.append("---")
        var text = lines.joined(separator: "\n") + "\n\n"
        if !task.preamble.isEmpty { text += task.preamble + "\n\n" }
        text += "## Description\n\n<!-- SECTION:DESCRIPTION:BEGIN -->\n"
        text += task.description.trimmingCharacters(in: .whitespacesAndNewlines)
        text += "\n<!-- SECTION:DESCRIPTION:END -->\n"
        if !task.rest.isEmpty { text += "\n" + task.rest.trimmingCharacters(in: .newlines) + "\n" }
        return text
    }

    /// Reads a task file as Backlog.md writes it (YAML header, "## Description" with or without its markers).
    public static func parse(_ text: String) -> BoardTask? {
        let lines = text.components(separatedBy: "\n")
        guard lines.first == "---", let close = lines.dropFirst().firstIndex(of: "---") else { return nil }
        var fields: [String: [String]] = [:]
        var scalars: [String: String] = [:]
        var other: [String] = []
        var index = 1
        while index < close {
            let line = lines[index]
            index += 1
            guard let colon = line.firstIndex(of: ":"), !line.hasPrefix(" ") else { continue }
            let key = String(line[..<colon])
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            var items: [String] = []
            var block = [line]
            while index < close, lines[index].hasPrefix(" ") {
                block.append(lines[index])
                let item = lines[index].trimmingCharacters(in: .whitespaces)
                if item.hasPrefix("- ") { items.append(unquoted(String(item.dropFirst(2)))) }
                index += 1
            }
            if value.hasPrefix("[") {
                items = value.dropFirst().dropLast().split(separator: ",")
                    .map { unquoted($0.trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty }
            }
            switch key {
            case "assignee", "labels", "references": fields[key] = items
            case "id", "title", "status", "created_date", "updated_date", "due_date", "priority": scalars[key] = unquoted(value)
            case "dependencies" where items.isEmpty: break
            default: other += block
            }
        }
        guard let id = scalars["id"], let title = scalars["title"] else { return nil }
        let body = lines[(close + 1)...].joined(separator: "\n")
        var description = ""
        var preamble = ""
        var rest = ""
        // What is before the description, written by hand, stays as it is (only the blank lines around it go)
        func kept(_ text: Substring) -> String {
            let text = text.trimmingCharacters(in: .newlines)
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : text
        }
        if let start = body.range(of: "## Description") {
            preamble = kept(body[..<start.lowerBound])
            let after = body[start.upperBound...]
            let end = after.range(of: "\n## ")?.lowerBound ?? after.endIndex
            description = after[..<end].components(separatedBy: "\n")
                .filter { !$0.hasPrefix("<!-- SECTION:DESCRIPTION:") }.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            rest = String(after[end...]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            // No description section: the whole text stays before the one written back, as it was
            preamble = kept(body[...])
        }
        var task = BoardTask(
            id: id, title: title, status: BoardStatus.english(scalars["status"] ?? statuses[0]),
            assignees: (fields["assignee"] ?? []).map { $0.hasPrefix("@") ? String($0.dropFirst()) : $0 },
            labels: fields["labels"] ?? [], created: scalars["created_date"] ?? "",
            due: scalars["due_date"].flatMap { $0.isEmpty ? nil : String($0.prefix(10)) },
            priority: scalars["priority"].flatMap { $0.isEmpty ? nil : $0 },
            references: fields["references"] ?? [], description: description)
        task.updated = scalars["updated_date"]
        task.otherFields = other
        task.preamble = preamble
        task.rest = rest
        return task
    }

    static func list(_ key: String, _ values: [String]) -> [String] {
        values.isEmpty ? ["\(key): []"] : ["\(key):"] + values.map { "  - \(quoted($0))" }
    }

    /// Single quotes always: titles hold colons, dates must stay text, names start with "@".
    static func quoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
    }

    static func unquoted(_ value: String) -> String {
        if value.count >= 2, value.hasPrefix("'"), value.hasSuffix("'") {
            return String(value.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
            return String(value.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"")
        }
        return value
    }
}

/// The open tasks of the todo note in Tasks format ("- [ ] text 📅 2026-09-29 ⏫ #acme-reg"), for the move to the board.
public func tasksFromTodoNote(_ markdown: String, owner: String) -> [BoardTask] {
    markdown.components(separatedBy: "\n").compactMap { line -> BoardTask? in
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("- [ ] ") else { return nil }
        var text = String(trimmed.dropFirst(6))
        var labels: [String] = []
        var due: String?
        var priority: String?
        if let match = text.range(of: #"📅 ?(\d{4}-\d{2}-\d{2})"#, options: .regularExpression) {
            due = String(text[match].suffix(10))
            text.removeSubrange(match)
        }
        for (mark, level) in [("⏫", "high"), ("🔺", "high"), ("🔼", "medium"), ("🔽", "low"), ("⏬", "low")] where text.contains(mark) {
            priority = priority ?? level
            text = text.replacingOccurrences(of: mark, with: "")
        }
        while let tag = text.range(of: #"(^|\s)#[\w-]+"#, options: .regularExpression) {
            labels.append(text[tag].trimmingCharacters(in: .whitespaces).dropFirst().description)
            text.removeSubrange(tag)
        }
        text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        let title = shortTitle(text)
        return BoardTask(
            title: title, assignees: [owner], labels: labels, due: due, priority: priority,
            description: text == title ? "" : text)
    }
}

/// A long line becomes a title of its first clause (from 30 characters on, up to ": ", ", ", "; " or " (", at most
/// 120 characters); the whole line stays in the description.
func shortTitle(_ text: String) -> String {
    guard text.count > 100 else { return text }
    let start = text.index(text.startIndex, offsetBy: 30)
    let cut = [": ", ", ", "; ", " ("].compactMap { text.range(of: $0, range: start..<text.endIndex)?.lowerBound }.min()
    if let cut, text.distance(from: text.startIndex, to: cut) <= 120 { return String(text[..<cut]) }
    return String(text.prefix(97)).trimmingCharacters(in: .whitespaces) + "…"
}


/// A task's title without the people it is done with: written once for each person, the same task names the other
/// one ("Preparare con Melchior le regole" for Ferruccio, "Preparare con Ferruccio le regole" for Melchior), so
/// without them both are "Preparare le regole". Only «con», «insieme a», «assieme a» (and, for the tasks written in
/// English, "with", "together with") followed by one of `people`, by the whole name in any order or by the first name.
public func taskTitle(_ title: String, without people: [String]) -> String {
    let names = people.flatMap { name -> [String] in
        let words = name.split(separator: " ").map(String.init)
        return nameOrders(name) + words.prefix(1)
    }
    var title = title
    // The longest first: «con Melchior Negri» before «con Melchior»
    for name in Set(names).sorted(by: { $0.count > $1.count }) where !name.isEmpty {
        let pattern = "(?<![\\p{L}\\p{N}])(con|insieme a|assieme a|together with|with)\\s+" + NSRegularExpression.escapedPattern(for: name)
            + "(?![\\p{L}\\p{N}])"
        title = title.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
    }
    return title.replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
}

/// Two tasks proposed from a call are the same work for more people: the same title, or the same once the names of
/// the people of both are taken away.
public func sameTask(_ a: String, people aPeople: [String], _ b: String, people bPeople: [String]) -> Bool {
    let key = { (title: String) in title.trimmingCharacters(in: .whitespaces).lowercased() }
    if key(a) == key(b) { return true }
    let everyone = aPeople + bPeople
    return key(taskTitle(a, without: everyone)) == key(taskTitle(b, without: everyone))
}

// MARK: - Tasks a call may close

/// The open tasks of a project that a call may show as done, decided otherwise or no longer needed (mine, the ones
/// waited for from others, in progress), the newest first: the note's assistant gets them with the transcript.
public func tasksACallMayClose(_ tasks: [BoardTask], project: String, limit: Int = 60) -> [BoardTask] {
    guard !project.isEmpty else { return [] }
    return Array(tasks.filter { !$0.isDone && $0.labels.contains(project) }
        .sorted { ($0.created, $0.number) > ($1.created, $1.number) }
        .prefix(limit))
}

/// One line per task, as the note's assistant reads them: "- TASK-12 · Send the plan · for Lucio Cavallin · since
/// 2026-11-20 · Waiting".
public func tasksACallMayCloseText(_ tasks: [BoardTask]) -> String {
    tasks.map { task in
        let people = task.assignees.isEmpty ? "" : " · for \(task.assignees.joined(separator: ", "))"
        return "- \(task.id) · \(task.title)\(people) · since \(task.created.prefix(10)) · \(task.status)"
    }.joined(separator: "\n")
}

/// Why a call closed a task, written at the end of its description: "from the call «2026-12-04 - Stand-up»: already
/// sent" ("dalla call «…»" with the notes in Italian).
public func callCloseReason(note: String, why: String?, language: NoteLanguage = .english) -> String {
    let why = why?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return "\(language.taskClosedByCall) «\(note)»" + (why.isEmpty ? "" : ": \(why)")
}
