import Foundation

/// The projects and the people the user works with, as kept in the vault note "00 - Projects and people map.md"
/// ("00 - Mappa progetti e persone.md" in the vaults set up in Italian): one `## Project` section each, with
/// `- field: values, separated, by commas` lines. The fields are English (`client`, `tag`, `keywords`, `Teams meetings`,
/// `people`, `vault`, `code`); the Italian ones of the maps written before are read too. "(to confirm)" (or
/// "(da confermare)") marks a guess and is ignored.
public struct ProjectMap: Sendable {
    public struct Project: Sendable, Equatable {
        public var name: String
        public var client = ""
        public var tag = ""
        public var status = ""
        /// Words that give the project away in a meeting title or a text
        public var words: [String] = []
        /// Teams meetings of the project, as their windows are titled
        public var meetings: [String] = []
        public var people: [String] = []
        /// Folders of the vault, relative to it
        public var vaultFolders: [String] = []
        /// A preferred subfolder for meeting notes. Transcripts always belong to the project root.
        public var notesSubfolder: String?
        public var noteFolder: String? {
            guard let root = vaultFolders.first else { return nil }
            return notesSubfolder.map { root + "/" + $0 } ?? root
        }
        public var codeFolders: [String] = []

        public init(name: String) {
            self.name = name
        }
    }

    public static let noteName = "00 - Projects and people map.md"
    /// The map's name in the vaults set up in Italian
    public static let italianNoteName = "00 - Mappa progetti e persone.md"

    /// The map's note in a vault: the English name, or the Italian one if that is the one there
    public static func noteURL(vault: URL) -> URL {
        let italian = vault.appendingPathComponent(italianNoteName)
        if !FileManager.default.fileExists(atPath: vault.appendingPathComponent(noteName).path),
           FileManager.default.fileExists(atPath: italian.path) {
            return italian
        }
        return vault.appendingPathComponent(noteName)
    }

    public var projects: [Project]

    public init(projects: [Project]) {
        self.projects = projects
    }

    public static func load(vault: URL) -> ProjectMap? {
        guard let markdown = try? String(contentsOf: noteURL(vault: vault), encoding: .utf8) else { return nil }
        let map = parse(markdown)
        return map.projects.isEmpty ? nil : map
    }

    public static func parse(_ markdown: String) -> ProjectMap {
        var projects: [Project] = []
        // "\n" first: a map that starts right with its first project keeps it
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        for section in ("\n" + normalized).components(separatedBy: "\n## ").dropFirst() {
            let lines = section.components(separatedBy: "\n")
            var project = Project(name: lines[0].trimmingCharacters(in: .whitespaces))
            for line in lines.dropFirst() where line.hasPrefix("- ") {
                guard let colon = line.firstIndex(of: ":") else { continue }
                let field = line[line.index(line.startIndex, offsetBy: 2)..<colon].trimmingCharacters(in: .whitespaces)
                let text = line[line.index(after: colon)...].replacingOccurrences(of: "(to confirm)", with: "")
                    .replacingOccurrences(of: "(da confermare)", with: "")
                let values = text.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                switch Self.englishField(field) {
                case "client": project.client = values.joined(separator: ", ")
                case "tag": project.tag = values.first ?? ""
                case "status": project.status = values.joined(separator: ", ")
                case "keywords": project.words = values
                case "Teams meetings": project.meetings = values
                case "people": project.people = values
                case "vault": project.vaultFolders = values
                case "notes folder", "cartella note":
                    if let folder = values.first, cleanVaultPath(folder) == folder,
                       !folder.hasPrefix("."), !folder.contains("/"), !folder.contains("\\"),
                       folder.lowercased() != transcriptionsFolderName.lowercased() {
                        project.notesSubfolder = folder
                    }
                case "code": project.codeFolders = values
                default: break
                }
            }
            projects.append(project)
        }
        return ProjectMap(projects: projects)
    }

    /// Field names in maps written in Italian and their English equivalents.
    public static let italianFields = [
        "cliente": "client", "etichetta": "tag", "stato": "status", "parole": "keywords", "riunioni Teams": "Teams meetings",
        "persone": "people", "codice": "code",
    ]

    static func englishField(_ field: String) -> String { italianFields[field] ?? field }

    /// Which project a call or a note is about: a known Teams meeting counts 5, a word of the project 3 in the
    /// title and 1 in the text, one of its people 2. Measured on the vault's dated notes on 30/10: 240 of 258
    /// guessed right (scripts/check-project-map.py).
    public func guess(title: String, people: [String] = [], text: String = "") -> (project: Project, score: Int)? {
        let scored = projects.map { project -> (project: Project, score: Int) in
            var score = 0
            for word in project.words {
                if Self.contains(title, word) { score += 3 } else if Self.contains(text, word) { score += 1 }
            }
            for meeting in project.meetings where title.localizedCaseInsensitiveContains(meeting) || text.localizedCaseInsensitiveContains(meeting) {
                score += 5
            }
            for person in project.people where people.contains(where: { sameName($0, person) }) || text.contains(person) {
                score += 2
            }
            return (project, score)
        }
        guard let best = scored.max(by: { $0.score < $1.score }), best.score > 0 else { return nil }
        return best
    }

    /// The project whose vault folder holds a note (path relative to the vault).
    public func project(ofNote path: String) -> Project? {
        location(ofNote: path)?.project
    }

    /// A registered subproject takes precedence over its parent regardless of map order.
    func location(ofNote path: String) -> (project: Project, root: String)? {
        var best: (project: Project, root: String)?
        for project in projects {
            for root in project.vaultFolders where path.hasPrefix(root + "/") && root.count > (best?.root.count ?? 0) {
                best = (project, root)
            }
        }
        return best
    }

    /// A whole word or phrase, whatever the case ("KT" not inside "markt").
    static func contains(_ text: String, _ word: String) -> Bool {
        let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: word) + "(?![\\p{L}\\p{N}])"
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

/// One person under two spellings: Teams writes the surname first ("Folloni Cesario" is "Cesario Folloni"), cuts
/// long names or misreads a letter.
public func sameName(_ a: String, _ b: String) -> Bool {
    let words = { (name: String) in Set(name.lowercased().split(separator: " ").map { $0.filter(\.isLetter) }) }
    return words(a) == words(b) || samePerson(a, b)
}

/// The ways a name may be written in a note: as it is, and with the surname moved ("Donati Maria Serena" read
/// from Teams is "Maria Serena Donati" in the notes).
public func nameOrders(_ name: String) -> [String] {
    let words = name.split(separator: " ").map(String.init)
    guard words.count >= 2 else { return [name] }
    let surnameLast = (words.dropFirst() + [words[0]]).joined(separator: " ")
    let surnameFirst = ([words[words.count - 1]] + words.dropLast()).joined(separator: " ")
    var orders: [String] = []
    for order in [name, surnameLast, surnameFirst] where !orders.contains(order) { orders.append(order) }
    return orders
}

/// The meeting names in the titles of Teams windows: "Compliance Coach: sessione tecnica | Contoso | account"
/// gives "Compliance Coach: sessione tecnica". Teams' own views (chat, calendar, activity…) are left out, and the
/// compact view of a call gives the call's name.
public func meetingTitles(fromWindowTitles titles: [String]) -> [String] {
    var seen = Set<String>()
    return titles.compactMap { title -> String? in
        guard teamsWindowKind(title) != .other,
              let first = teamsCallTitle(title).components(separatedBy: " | ").first?.trimmingCharacters(in: .whitespaces),
              seen.insert(first).inserted
        else { return nil }
        return first
    }
}

/// Which meeting and project a call is: among the meeting titles of the open Teams windows, the one that gives a
/// project away best (a pop-out chat may be open too); without any, the people say the project.
public func callContext(map: ProjectMap, titles: [String], people: [String])
    -> (meeting: String?, project: ProjectMap.Project?)
{
    let best = titles.compactMap { title in map.guess(title: title, people: people).map { (title: title, guess: $0) } }
        .max { $0.guess.score < $1.guess.score }
    if let best { return (best.title, best.guess.project) }
    return (titles.first, map.guess(title: "", people: people)?.project)
}

/// A note of the vault that helps before or during a call.
public struct RelatedNote: Sendable, Equatable, Identifiable {
    public var id: String { path }
    /// yyyy-MM-dd
    public var date: String
    public var title: String
    /// Relative to the vault
    public var path: String
    /// Why it is shown: "same meeting", "project", "with Piero Galassi Righi"
    public var reason: String

    public init(date: String, title: String, path: String, reason: String) {
        self.date = date
        self.title = title
        self.path = path
        self.reason = reason
    }
}

/// The notes to look at before a call: the last ones of the same Teams meeting, then the project's latest (in its
/// folders, or anywhere with the project in the title, like the meeting inbox), then the latest with the people in
/// the call. At most `limit`, newest first within each kind, never twice.
public func relatedNotes(
    vault: URL, map: ProjectMap, project: ProjectMap.Project?, meeting: String?, people: [String], limit: Int = 3
) -> [RelatedNote] {
    let dated = try! NSRegularExpression(pattern: #"^(\d{4}-\d{2}-\d{2}) - (.+)\.md$"#)
    // Paths relative to the vault also when it is reached through a link (/var → /private/var)
    let vault = vault.resolvingSymlinksInPath()
    var notes: [(date: String, title: String, path: String)] = []
    if let walker = FileManager.default.enumerator(at: vault, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
        for case let url as URL in walker {
            let name = url.lastPathComponent
            guard let match = dated.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) else { continue }
            let part = { (i: Int) in String(name[Range(match.range(at: i), in: name)!]) }
            let path = String(url.resolvingSymlinksInPath().path.dropFirst(vault.path.count + 1))
            notes.append((part(1), part(2), path))
        }
    }
    notes.sort { $0.date > $1.date }
    var result: [RelatedNote] = []
    func add(_ note: (date: String, title: String, path: String), _ reason: String) {
        guard result.count < limit, !result.contains(where: { $0.path == note.path }) else { return }
        result.append(RelatedNote(date: note.date, title: note.title, path: note.path, reason: reason))
    }
    let recent = notes.prefix(400)
    let text = { (path: String) in (try? String(contentsOf: vault.appendingPathComponent(path), encoding: .utf8)) ?? "" }
    // The same meeting: its title quoted in the note ("**Riunione Teams:** \"…\"", as the notes from calls write it),
    // or a long title in the note's name; a short one ("Sync") would be everywhere
    if let meeting, !meeting.isEmpty {
        for note in recent where text(note.path).localizedCaseInsensitiveContains("\"\(meeting)\"")
            || (meeting.count >= 15 && note.title.localizedCaseInsensitiveContains(meeting)) {
            add(note, "same meeting")
        }
    }
    if let project {
        let mine = recent.filter { note in
            project.vaultFolders.contains { note.path.hasPrefix($0 + "/") } || map.guess(title: note.title)?.project == project
        }
        for note in mine.prefix(limit) { add(note, "project") }
    }
    for person in people where result.count < limit {
        let orders = nameOrders(person)
        if let note = recent.first(where: { note in orders.contains { text(note.path).contains($0) } }) {
            add(note, "with \(person)")
        }
    }
    return result
}
