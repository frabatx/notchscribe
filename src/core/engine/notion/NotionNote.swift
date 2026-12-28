import Foundation

/// A call's note as a Notion page: the text in Notion's Markdown (version "v2"), the pictures marked by placeholders
/// (they are uploaded apart and put in their place), the call's facts as the database's properties.
public struct NotionNoteText: Equatable, Sendable {
    /// The page's text, without the properties and the title (the page has its own)
    public var markdown: String
    /// The pictures' names (as in `![[name.jpg]]`), in the order of their placeholders
    public var images: [String]
    /// The `tags` of the note's properties
    public var tags: [String]

    /// The paragraph that stands where the `index`-th picture goes, until it is put there.
    public static func placeholder(_ index: Int) -> String { "NOTCHSCRIBE_IMMAGINE_\(index + 1)" }
}

/// The draft (Markdown in Obsidian's style) as Notion's Markdown: no properties and no first title; each picture a
/// placeholder paragraph of its own; links to notes as plain text (they are not in Notion); nested lists indented
/// with tabs, which Notion reads whatever the indentation unit was.
public func notionNoteText(_ markdown: String) -> NotionNoteText {
    var lines = markdown.components(separatedBy: "\n")
    var tags: [String] = []
    // The properties: only the tags are kept, the call's facts come from the recording
    if lines.first == "---", let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
        tags = frontmatterList("tags", in: Array(lines[1..<end]))
        lines.removeSubrange(0...end)
    }
    while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
    if let first = lines.first, first.hasPrefix("# ") { lines.removeFirst() }

    let embed = try! NSRegularExpression(pattern: #"!\[\[([^\]\|#\n]+)(?:\|[^\]\n]*)?\]\]"#)
    var images: [String] = []
    var result: [String] = []
    var fence = false
    let unit = listIndentUnit(lines)
    for line in lines {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fence.toggle() }
        if fence || trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
            result.append(line)
            continue
        }
        let matches = embed.matches(in: line, range: NSRange(line.startIndex..., in: line))
        guard !matches.isEmpty else {
            result.append(tabIndented(line, unit: unit))
            continue
        }
        // A picture is a block of its own: the text around it goes in paragraphs before and after
        var last = line.startIndex
        for match in matches {
            guard let whole = Range(match.range, in: line), let name = Range(match.range(at: 1), in: line) else { continue }
            let before = line[last..<whole.lowerBound].trimmingCharacters(in: .whitespaces)
            if !before.isEmpty { result += [tabIndented(before, unit: unit), ""] }
            result += ["", NotionNoteText.placeholder(images.count), ""]
            images.append(line[name].trimmingCharacters(in: .whitespaces))
            last = whole.upperBound
        }
        let after = line[last...].trimmingCharacters(in: .whitespaces)
        if !after.isEmpty { result += ["", after] }
    }
    // Links to other notes: their names, as text
    let text = plainMarkdown(notionSections(result).joined(separator: "\n"), at: "", resolve: { _ in nil })
        .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    return NotionNoteText(markdown: text + "\n", images: images, tags: tags)
}

/// The note's sections with Notion's blocks: the summary in a callout, the long parts that are read when needed
/// (positions, marked moments, references) in toggle headings, closed. A section with a picture stays as it is: the
/// picture's placeholder has to be on the page's first level to be found.
private func notionSections(_ lines: [String]) -> [String] {
    let toggled: Set<String> = ["positions", "marked moments", "references", "posizioni", "momenti segnati", "riferimenti"]
    let highlighted: Set<String> = ["summary", "riassunto"]
    var sections: [(heading: String?, body: [String])] = [(nil, [])]
    var fence = false
    for line in lines {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fence.toggle() }
        if !fence, line.hasPrefix("## ") {
            sections.append((String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces), []))
        } else {
            sections[sections.count - 1].body.append(line)
        }
    }
    var result: [String] = []
    for section in sections {
        let body = section.body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let heading = section.heading else {
            if !body.isEmpty { result += [body, ""] }
            continue
        }
        // "Summary", "Marked moments ⭐": the words count, not the emoji or the case
        let key = heading.lowercased().trimmingCharacters(in: CharacterSet.letters.union(.whitespaces).inverted)
            .trimmingCharacters(in: .whitespaces)
        let plain = body.contains("NOTCHSCRIBE_IMMAGINE_") || body.contains("```") || body.isEmpty
        if highlighted.contains(key), let callout = summaryCallout(heading, body) {
            result += callout
        } else if !plain, toggled.contains(key) {
            result += ["<toggle heading=\"h2\">", heading, "", body, "</toggle>", ""]
        } else {
            result += ["## \(heading)", "", body, ""]
        }
    }
    return result
}

/// The summary in a callout: its first paragraphs, up to a sub-heading, a picture, a list, a table or code (they
/// stay after it, as they are). Nil when it starts with one of those.
private func summaryCallout(_ heading: String, _ body: String) -> [String]? {
    let paragraphs = body.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .newlines) }.filter { !$0.isEmpty }
    let block = try! NSRegularExpression(pattern: #"^(#|NOTCHSCRIBE_IMMAGINE_|```|~~~|\||>|<|[-*+] |\d+[.)] |\t)"#)
    let stop = paragraphs.firstIndex { block.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil } ?? paragraphs.count
    guard stop > 0 else { return nil }
    var lines = ["## \(heading)", "", "<callout icon=\"📝\" color=\"gray_bg\">", paragraphs[0]]
    if stop > 1 { lines += ["", paragraphs[1..<stop].joined(separator: "\n\n")] }
    lines += ["</callout>", ""]
    if stop < paragraphs.count { lines += [paragraphs[stop...].joined(separator: "\n\n"), ""] }
    return lines
}

/// The engine's transcript as the text of its Notion page: who spoke, the marked moments and the words, each turn a
/// paragraph with the speaker on the first line. The technical parts stay out, as in the vault's transcript; headings
/// and labels in English, also from a transcript the engine wrote before in Italian.
public func notionTranscriptText(_ engine: String, language: NoteLanguage = .english) -> String {
    let header = [TranscriptFormat.duration, TranscriptFormat.speakers].compactMap { TranscriptFormat.line($0, in: engine) }
        .map { TranscriptFormat.englishLine($0.trimmingCharacters(in: .whitespaces)) }
    func section(_ title: String) -> (heading: String, text: String)? {
        guard let start = TranscriptFormat.heading(title, in: engine) else { return nil }
        let rest = engine[start.upperBound...]
        let end = rest.range(of: "\n## ")?.lowerBound ?? rest.endIndex
        return (title, rest[..<end].trimmingCharacters(in: .whitespacesAndNewlines))
    }
    var parts = [language == .italian ? "Trascrizione automatica della call, fatta sul Mac da notchscribe."
                 : "Automatic transcript of the call, made on the Mac by notchscribe."]
    if !header.isEmpty { parts.append(header.joined(separator: "\\\n")) }
    for title in [TranscriptFormat.markers, TranscriptFormat.transcript] {
        guard let (heading, text) = section(title) else { continue }
        parts.append(heading)
        // "**Nome** [00:01 → 00:05]" and ": parole" on the next line: one paragraph, the words on a line of their own
        parts.append(text.replacingOccurrences(of: #"(\*\*[^\n]*\])[ \t]*\n: "#, with: "$1\\\\\n", options: .regularExpression))
    }
    return parts.joined(separator: "\n\n") + "\n"
}

/// A long text in pieces of at most `limit` characters, cut between paragraphs: one request each.
public func notionChunks(_ text: String, limit: Int = 60_000) -> [String] {
    var chunks: [String] = []
    var current = ""
    for paragraph in text.components(separatedBy: "\n\n") {
        if !current.isEmpty, current.count + paragraph.count + 2 > limit {
            chunks.append(current)
            current = ""
        }
        current += (current.isEmpty ? "" : "\n\n") + paragraph
    }
    if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { chunks.append(current) }
    return chunks
}

/// The items of a list property in the frontmatter: `tags: [a, b]` or one per line.
func frontmatterList(_ key: String, in lines: [String]) -> [String] {
    guard let index = lines.firstIndex(where: { $0.hasPrefix(key + ":") }) else { return [] }
    let value = lines[index].dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
    let clean = { (item: Substring) in item.trimmingCharacters(in: CharacterSet(charactersIn: " \"'#")) }
    if value.hasPrefix("[") {
        return value.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).split(separator: ",").map(clean).filter { !$0.isEmpty }
    }
    if !value.isEmpty { return [clean(Substring(value))] }
    return lines[(index + 1)...].prefix { $0.hasPrefix("  -") || $0.hasPrefix("- ") }
        .map { clean($0.drop { $0 == " " }.dropFirst()) }.filter { !$0.isEmpty }
}

/// The smallest indentation of a nested list item (2 or 4 spaces, usually): one level.
private func listIndentUnit(_ lines: [String]) -> Int {
    let item = try! NSRegularExpression(pattern: #"^( +)([-*+]|\d+[.)]) "#)
    let indents = lines.compactMap { line in
        item.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)).map { $0.range(at: 1).length }
    }
    return max(indents.min() ?? 2, 1)
}

/// A nested list item with a tab per level, as Notion wants them.
private func tabIndented(_ line: String, unit: Int) -> String {
    guard let match = line.range(of: #"^ +(?=([-*+]|\d+[.)]) )"#, options: .regularExpression) else { return line }
    let levels = Int((Double(line.distance(from: match.lowerBound, to: match.upperBound)) / Double(unit)).rounded())
    return String(repeating: "\t", count: max(levels, 1)) + line[match.upperBound...]
}

/// The properties of a Notion database (a "data source"), as far as notes need them.
public struct NotionSchema: Equatable, Sendable {
    /// The title property's name ("Name", "Nome", "Titolo"…)
    public var title: String
    /// Every other property: its name and type ("date", "select", "multi_select", "number", "rich_text"…)
    public var types: [String: String]
    /// The options of the select and multi-select properties
    public var options: [String: [String]]
    /// The relation properties: the data source each one points to
    public var relations: [String: String]

    public init(title: String, types: [String: String], options: [String: [String]] = [:], relations: [String: String] = [:]) {
        self.title = title
        self.types = types
        self.options = options
        self.relations = relations
    }

    /// From the data source as Notion returns it.
    public init?(json: [String: Any]) {
        guard let properties = json["properties"] as? [String: [String: Any]] else { return nil }
        var title: String?
        var types: [String: String] = [:]
        var options: [String: [String]] = [:]
        var relations: [String: String] = [:]
        for (name, property) in properties {
            guard let type = property["type"] as? String else { continue }
            if type == "title" { title = name; continue }
            types[name] = type
            let config = property[type] as? [String: Any]
            if let choices = config?["options"] as? [[String: Any]] {
                options[name] = choices.compactMap { $0["name"] as? String }
            }
            if type == "relation", let target = config?["data_source_id"] as? String { relations[name] = target }
        }
        guard let title else { return nil }
        self.init(title: title, types: types, options: options, relations: relations)
    }

    /// The properties a call's note fills, with the names they get when the app adds them and the types that fit.
    public static let wanted: [(key: String, name: String, names: [String], types: [String], create: String)] = [
        ("data", "Date", ["date", "data", "quando", "when"], ["date"], "date"),
        ("progetto", "Project", ["project", "progetto"], ["relation", "select", "multi_select", "rich_text"], "select"),
        ("cliente", "Client", ["client", "cliente", "customer"], ["select", "multi_select", "rich_text"], "select"),
        ("partecipanti", "Participants", ["participants", "partecipanti", "persone", "people"],
         ["relation", "multi_select", "rich_text"], "multi_select"),
        ("minuti", "Minutes", ["minutes", "minuti", "durata", "duration"], ["number"], "number"),
        ("riunione", "Meeting", ["meeting", "riunione"], ["rich_text", "select"], "rich_text"),
        ("tags", "Tags", ["tags", "tag", "etichette"], ["multi_select", "rich_text"], "multi_select"),
        ("registrazione", "Recording", ["recording", "registrazione"], ["rich_text"], "rich_text"),
    ]

    /// The database a relation of `wanted` points to ("progetto" → the projects' data source), when it is one.
    public func related(_ key: String) -> String? {
        property(key).flatMap { $0.type == "relation" ? relations[$0.name] : nil }
    }

    /// The relation property that points to another data source ("Decisioni" → the decisions' one)
    public func relation(named names: [String]) -> (name: String, dataSource: String)? {
        for name in names {
            if let found = relations.first(where: { $0.key.lowercased() == name }) { return (found.key, found.value) }
        }
        return nil
    }

    /// The database's property for one of `wanted`, by name (any case) and with a type that fits.
    public func property(_ key: String) -> (name: String, type: String)? {
        guard let wanted = Self.wanted.first(where: { $0.key == key }) else { return nil }
        for name in wanted.names {
            if let found = types.first(where: { $0.key.lowercased() == name }), wanted.types.contains(found.value) {
                return (found.key, found.value)
            }
        }
        return nil
    }

    /// The names of `wanted` the database has not (or has with a type that does not fit). A column with one of its
    /// names (the Italian "Minuti" for "Minutes") is never added again, whatever its type.
    public var missing: [String] {
        Self.wanted.filter { wanted in
            property(wanted.key) == nil && !types.keys.contains { wanted.names.contains($0.lowercased()) || $0 == wanted.name }
        }.map(\.name)
    }

    /// The projects to choose from when the project property is a select: its options (with a relation they are the
    /// pages of the projects' database, read apart)
    public var projects: [String] {
        property("progetto").flatMap { options[$0.name] } ?? []
    }

    public var supportsProjectRegistration: Bool {
        guard let field = property("progetto") else { return false }
        return related("progetto") != nil || ["select", "multi_select"].contains(field.type)
    }

    /// The request's body that adds the missing properties.
    public var missingProperties: [String: Any] {
        var properties: [String: Any] = [:]
        for wanted in Self.wanted where missing.contains(wanted.name) {
            properties[wanted.name] = ["type": wanted.create, wanted.create: [String: Any]()]
        }
        return properties
    }

    /// A page's properties: the title and the call's facts, each in the database's property that fits. `related`:
    /// for the facts whose property is a relation ("progetto", "partecipanti"), the pages it points to.
    public func page(
        title: String, facts: CallFacts, tags: [String], recording: String? = nil, related: [String: [String]] = [:],
        timeZone: TimeZone = .current
    ) -> [String: Any] {
        var page: [String: Any] = [self.title: ["title": [richText(title)]]]
        func set(_ key: String, _ values: [String]) {
            guard let (name, type) = property(key) else { return }
            if type == "relation" {
                if let pages = related[key], !pages.isEmpty { page[name] = ["relation": pages.map { ["id": $0] }] }
                return
            }
            guard !values.isEmpty else { return }
            // Notion's options cannot have commas
            let names = values.map { $0.replacingOccurrences(of: ",", with: " ").trimmingCharacters(in: .whitespaces) }
            switch type {
            case "select": page[name] = ["select": ["name": names[0]]]
            case "multi_select": page[name] = ["multi_select": names.map { ["name": $0] }]
            case "rich_text": page[name] = ["rich_text": [richText(values.joined(separator: ", "))]]
            default: break
            }
        }
        set("registrazione", recording.map { [$0] } ?? [])
        if let (name, _) = property("data") {
            page[name] = ["date": ["start": notionDate(day: facts.date, time: facts.time, timeZone: timeZone)]]
        }
        if let (name, _) = property("minuti"), let minutes = facts.minutes { page[name] = ["number": minutes] }
        set("progetto", facts.project.map { [$0] } ?? [])
        set("cliente", facts.client.map { [$0] } ?? [])
        set("partecipanti", facts.people)
        set("riunione", facts.meeting.map { [$0] } ?? [])
        set("tags", tags)
        return page
    }
}

/// A text in a Notion property (at most 2000 characters)
func richText(_ text: String) -> [String: Any] {
    ["type": "text", "text": ["content": String(text.prefix(2000))]]
}

/// "2026-11-24" and "10:05" as Notion's date: with the time, its offset on that day ("2026-11-24T10:05:00+01:00").
public func notionDate(day: String, time: String?, timeZone: TimeZone = .current) -> String {
    guard let time else { return day }
    let parser = DateFormatter()
    parser.locale = Locale(identifier: "en_US_POSIX")
    parser.timeZone = timeZone
    parser.dateFormat = "yyyy-MM-dd HH:mm"
    guard let date = parser.date(from: "\(day) \(time)") else { return day }
    let formatter = ISO8601DateFormatter()
    formatter.timeZone = timeZone
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.string(from: date)
}
