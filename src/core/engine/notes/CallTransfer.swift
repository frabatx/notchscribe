import Foundation

/// A call's note on its way from one place to another (an Obsidian vault, a plain Markdown folder, a Notion
/// database), in one shape for all: the properties, the text in Obsidian's style, its pictures as files, its
/// transcript. The places are only read where it comes from: it is always a copy.
public struct TransferCall: Sendable {
    /// Where it comes from: its path inside the folder, or its Notion page's id
    public var id: String
    /// The note's name (the file's, without ".md"; the page's title)
    public var title: String
    /// Its folder inside the notes folder; empty when it comes from Notion (the project decides)
    public var folder: String
    public var properties: [(key: String, value: PropertyValue)]
    /// The text in Obsidian's style, with its "# title", without the properties
    public var body: String
    /// The pictures it shows (`![[name]]` in `body`), as files on this Mac
    public var images: [TransferImage]
    /// The transcript's text (the engine's sections: who spoke, marked moments, the words), without properties
    public var transcript: String?
    /// The transcript's own name, when it has one (older ones: "… (trascrizione 14-58)"); otherwise "<note> (transcript)"
    public var transcriptTitle: String?
    /// What could not be read where it comes from (a picture that did not download): the call is brought all the
    /// same, and these are reported with it
    public var problems: [String] = []

    public init(
        id: String, title: String, folder: String, properties: [(key: String, value: PropertyValue)], body: String,
        images: [TransferImage] = [], transcript: String? = nil
    ) {
        self.id = id
        self.title = title
        self.folder = folder
        self.properties = properties
        self.body = body
        self.images = images
        self.transcript = transcript
    }

    /// A property by its name; a call's property also by its Italian name (`project` finds `progetto`)
    public func property(_ key: String) -> PropertyValue? {
        let names = (CallKey(rawValue: key) ?? CallKey.allCases.first { $0.italian == key })?.names ?? [key]
        return properties.first { names.contains($0.key) }?.value
    }

    public func text(_ key: String) -> String? {
        switch property(key) {
        case .raw(let value)?, .text(let value)?: return value.isEmpty ? nil : value
        case .list(let values)?: return values.first
        case nil: return nil
        }
    }

    public func list(_ key: String) -> [String] {
        switch property(key) {
        case .list(let values)?: return values
        case .raw(let value)? where value.hasPrefix("[") && value.hasSuffix("]"):
            return value.dropFirst().dropLast().split(separator: ",")
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }.filter { !$0.isEmpty }
        case .raw(let value)?, .text(let value)?: return value.isEmpty ? [] : [value]
        case nil: return []
        }
    }

    /// The call's facts from its properties: day and time ("date"), minutes, project, client, people, meeting.
    public var facts: CallFacts {
        let when = text(CallKey.date.rawValue) ?? ""
        let day = String(when.prefix(10))
        let time = when.count >= 16 ? String(when.dropFirst(11).prefix(5)) : nil
        return CallFacts(
            date: day, time: time, minutes: text(CallKey.minutes.rawValue).flatMap { Int($0) }, project: text(CallKey.project.rawValue),
            client: text(CallKey.client.rawValue), people: list(CallKey.participants.rawValue), meeting: text(CallKey.meeting.rawValue))
    }
}

public struct TransferImage: Sendable, Equatable {
    /// As the note embeds it: the file's name
    public var name: String
    public var file: URL
    /// Where it was inside the notes folder it comes from: kept between two folders
    public var path: String?

    public init(name: String, file: URL, path: String? = nil) {
        self.name = name
        self.file = file
        self.path = path
    }
}

// MARK: - Properties

/// A note's properties (the YAML at its top, as notchscribe writes it: `key: value`, `key: [a, b]`, lists one item
/// per line) and the rest of its text.
public func parseProperties(_ markdown: String) -> (properties: [(key: String, value: PropertyValue)], body: String) {
    var lines = markdown.components(separatedBy: "\n")
    guard lines.first == "---", let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
        return ([], markdown)
    }
    let block = Array(lines[1..<end])
    lines.removeSubrange(0...end)
    let clean = { (text: Substring) -> String in
        var value = text.trimmingCharacters(in: .whitespaces)
        if value.count >= 2, let first = value.first, let last = value.last, (first == "\"" && last == "\"") || (first == "'" && last == "'") {
            value = String(value.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"")
        }
        return value
    }
    var properties: [(key: String, value: PropertyValue)] = []
    var index = 0
    while index < block.count {
        let line = block[index]
        index += 1
        guard let colon = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("-") else { continue }
        let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
        let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        if value.isEmpty {
            var items: [String] = []
            while index < block.count, block[index].trimmingCharacters(in: .whitespaces).hasPrefix("- ") {
                items.append(clean(block[index].trimmingCharacters(in: .whitespaces).dropFirst(2)))
                index += 1
            }
            properties.append((key, .list(items)))
        } else if value.hasPrefix("[") && value.hasSuffix("]") && !value.hasPrefix("[[") {
            // Inline lists stay as written (`list` reads them)
            properties.append((key, .raw(value)))
        } else if value.hasPrefix("\"") || value.hasPrefix("'") {
            properties.append((key, .text(clean(Substring(value)))))
        } else {
            properties.append((key, .raw(value)))
        }
    }
    return (properties, lines.joined(separator: "\n"))
}

// MARK: - Plain Markdown back to Obsidian

/// The other way of `plainMarkdown`: in a plain folder's note (`file`, inside `root`) the relative links to notes and
/// pictures of the folder become Obsidian's `[[Nota]]` and `![[foto.jpg]]`; in the properties a relative path to a
/// note becomes `[[Nota]]`. Links to the web and to files that are not there stay as they are.
public func obsidianMarkdown(_ markdown: String, at file: String, root: URL) -> String {
    let folder = root.appendingPathComponent((file as NSString).deletingLastPathComponent)
    let link = try! NSRegularExpression(pattern: #"(!?)\[([^\]\n]*)\]\((<[^>\n]+>|[^)\s]+)\)"#)
    func target(_ destination: String) -> URL? {
        var path = destination.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
        if path.contains("://") || path.hasPrefix("mailto:") || path.hasPrefix("#") { return nil }
        if let hash = path.firstIndex(of: "#") { path = String(path[..<hash]) }
        path = path.removingPercentEncoding ?? path
        let url = folder.appendingPathComponent(path).standardizedFileURL
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    func convert(_ text: String) -> String {
        var result = ""
        var last = text.startIndex
        for match in link.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let whole = Range(match.range, in: text), let label = Range(match.range(at: 2), in: text),
                  let destination = Range(match.range(at: 3), in: text), let url = target(String(text[destination]))
            else { continue }
            result += text[last..<whole.lowerBound]
            last = whole.upperBound
            let name = url.lastPathComponent.precomposedStringWithCanonicalMapping
            if Range(match.range(at: 1), in: text).map({ !text[$0].isEmpty }) == true {
                result += "![[\(name)]]"
            } else {
                let title = name.lowercased().hasSuffix(".md") ? String(name.dropLast(3)) : name
                let shown = String(text[label])
                result += shown == title || shown.isEmpty ? "[[\(title)]]" : "[[\(title)|\(shown)]]"
            }
        }
        return result + text[last...]
    }
    var lines = markdown.components(separatedBy: "\n")
    var inProperties = lines.first == "---"
    var fence = false
    for index in lines.indices {
        let line = lines[index]
        if index > 0, inProperties, line.trimmingCharacters(in: .whitespaces) == "---" {
            inProperties = false
            continue
        }
        if inProperties {
            // `trascrizione: "../00_Transcriptions/Nota (trascrizione).md"` → `"[[Nota (trascrizione)]]"`, the same for
            // a list's items (`  - "../Altra.md"`)
            if line.hasSuffix(".md\"") || line.hasSuffix(".md"),
               let start = line.range(of: #"^(\s*-\s+|[^:\s][^:]*:\s*)"#, options: .regularExpression) {
                let value = line[start.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
                if let url = target(value) {
                    let name = url.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping
                    lines[index] = line[..<start.upperBound] + "\"[[\(name)]]\""
                }
            }
            continue
        }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fence.toggle(); continue }
        if fence || !line.contains("](") { continue }
        lines[index] = line.components(separatedBy: "`").enumerated()
            .map { $0.offset.isMultiple(of: 2) ? convert($0.element) : $0.element }
            .joined(separator: "`")
    }
    return lines.joined(separator: "\n")
}

// MARK: - Reading a folder

/// Notes with a linked transcript or an explicit meeting marker, together with the linked files and
/// with their pictures. `plain`: the folder is plain Markdown (relative links), read back into Obsidian's style.
/// `map` gives the project of the notes without one, from their folder.
public func readCalls(from root: URL, plain: Bool, map: ProjectMap) -> [TransferCall] {
    let names = NoteNames(scanning: root)
    guard let files = FileManager.default.enumerator(
        at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
    else { return [] }
    var calls: [TransferCall] = []
    for case let file as URL in files where file.pathExtension.lowercased() == "md" {
        guard let path = relativeFilePath(file, in: root), var text = try? String(contentsOf: file, encoding: .utf8),
              text.hasPrefix("---"), text.range(of: #"(?m)^(transcript|trascrizione|notchscribe):"#, options: .regularExpression) != nil
        else { continue }
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
        // The disk may spell "à" in two ways; the notes spell it in one
        let relative = path.precomposedStringWithCanonicalMapping
        if plain { text = obsidianMarkdown(text, at: relative, root: root) }
        var (properties, body) = parseProperties(text)
        guard properties.contains(where: { CallKey.transcript.names.contains($0.key) ||
            ($0.key == "notchscribe" && ($0.value == .text(CallKey.meetingTag) || $0.value == .raw(CallKey.meetingTag)))
        }) else { continue }
        // The pictures: found by name (or by path) in the folder, embedded by name
        var images: [TransferImage] = []
        let embed = try! NSRegularExpression(pattern: #"!\[\[([^\]\|#\n]+)(\|[^\]\n]*)?\]\]"#)
        for match in embed.matches(in: body, range: NSRange(body.startIndex..., in: body)) {
            guard let range = Range(match.range(at: 1), in: body) else { continue }
            let name = String(body[range]).trimmingCharacters(in: .whitespaces)
            guard ["jpg", "jpeg", "png", "gif", "webp", "heic"].contains((name as NSString).pathExtension.lowercased()),
                  let found = names.resolve(name)
            else { continue }
            let image = TransferImage(
                name: (name as NSString).lastPathComponent.precomposedStringWithCanonicalMapping, file: root.appendingPathComponent(found),
                path: found)
            if !images.contains(image) { images.append(image) }
        }
        body = embedsByName(body, images: images.map(\.name))
        // The transcript: the note its property points to
        var transcript: String?
        var transcriptTitle: String?
        let linked = properties.first { CallKey.transcript.names.contains($0.key) }.flatMap { property -> String? in
            if case .text(let value) = property.value { return value }
            if case .raw(let value) = property.value { return value }
            return nil
        }
        if let linked, let name = linked.range(of: #"(?<=\[\[)[^\]\|]+"#, options: .regularExpression).map({ String(linked[$0]) }),
           let found = names.resolve(name),
           var source = try? String(contentsOf: root.appendingPathComponent(found), encoding: .utf8) {
            if plain { source = obsidianMarkdown(source, at: found, root: root) }
            transcript = transcriptWords(parseProperties(source).body)
            transcriptTitle = ((found as NSString).lastPathComponent as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping
        }
        // The transcript's link is written again where it was, with its new name
        // The project from the folder, when the note does not say it
        if !properties.contains(where: { CallKey.project.names.contains($0.key) }), let project = map.project(ofNote: relative) {
            properties.append((CallKey.project.rawValue, .text(project.name)))
        }
        var call = TransferCall(
            id: relative, title: file.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping,
            folder: (relative as NSString).deletingLastPathComponent, properties: properties, body: body,
            images: images, transcript: transcript)
        call.transcriptTitle = transcriptTitle
        calls.append(call)
    }
    return calls.sorted { $0.id < $1.id }
}

/// A saved transcript's words without its head (title, the line with the note's link): the engine's sections, as
/// `vaultTranscript` and `notionTranscriptText` read them. The headings and labels of a transcript saved before in
/// Italian ("**Durata:**", "## Trascrizione"…) come out in English, as every transcript is written now.
public func transcriptWords(_ body: String) -> String {
    let lines = body.components(separatedBy: "\n")
    let heads = TranscriptFormat.forms(TranscriptFormat.duration) + TranscriptFormat.forms(TranscriptFormat.speakers) + ["## "]
    let start = lines.firstIndex { line in heads.contains { line.hasPrefix($0) } } ?? 0
    return "# Transcript\n\n"
        + lines[start...].map(TranscriptFormat.englishLine).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        + "\n"
}

// MARK: - Writing to a folder

/// A title (a Notion page's, a note's) as the name of one file: a slash or a backslash would make it a path to
/// another folder, so they become "-"; the quotes around it and the dots in front of it go (no hidden file).
public func noteFileName(_ title: String) -> String {
    let name = title.replacingOccurrences(of: #"[/\\]"#, with: "-", options: .regularExpression)
        .trimmingCharacters(in: CharacterSet(charactersIn: " `\"'«»\n\t"))
        .replacingOccurrences(of: #"^[.\s]+"#, with: "", options: .regularExpression)
    return name.isEmpty ? "Untitled" : name
}

/// Writes a call in a notes folder, as notchscribe saves them: the note in its folder (or the project's, or
/// `inbox`), the transcript in `<project folder>/00_Transcriptions`, the pictures in `<attachments>/<project>`;
/// never over an existing file. `plain`: plain Markdown with relative links. Returns the note's file.
public func writeCall(
    _ call: TransferCall, to root: URL, plain: Bool, attachments: String, inbox: String, map: ProjectMap,
    folders: FolderChoices = FolderChoices(), language: NoteLanguage = .english, createBase: Bool = true
) throws -> URL {
    let fileManager = FileManager.default
    let project = call.text(CallKey.project.rawValue)
    // Where it was (between two folders); else where the notes of the same Teams meeting went (from Notion, which
    // has no folders: the sprint's «Call» rather than the project's top folder); else the project's folder
    let meeting = call.text(CallKey.meeting.rawValue).map { [$0] } ?? []
    let day = call.facts.date.isEmpty ? nil : String(call.facts.date.prefix(10))
    let folder = cleanVaultPath(!call.folder.isEmpty ? call.folder
        : folders.folders(for: meeting, limit: 1, in: root, day: day).first
        ?? project.flatMap { name in map.projects.first { $0.name == name }?.vaultFolders.first } ?? inbox)
    // Paths inside the notes folder are put together here, never taken back from the disk's (where /tmp and
    // /private/tmp are the same folder)
    let inside = { (relative: String) in root.appendingPathComponent(relative) }
    // The title is one file name, never a path ("Alfa/Plan" → "Alfa-Plan"): the free name is looked for where the
    // note really goes, so nothing is written over an existing file
    let noteName = freeFileName(for: inside(folder).appendingPathComponent(noteFileName(call.title) + ".md")).lastPathComponent
        .precomposedStringWithCanonicalMapping
    let notePath = folder.isEmpty ? noteName : folder + "/" + noteName
    let note = inside(notePath)
    let name = (noteName as NSString).deletingPathExtension

    // The pictures: where they were between two folders, otherwise in <attachments>/<project>; a name taken by
    // another file gets a number, and the note embeds the new name
    var body = call.body
    var names = NoteNames()
    for image in call.images where fileManager.fileExists(atPath: image.file.path) {
        var path = image.path ?? (attachments + "/" + cleanVaultPath(project ?? "notchscribe") + "/" + image.name)
        var counter = 2
        while fileManager.fileExists(atPath: inside(path).path) {
            let stem = (image.name as NSString).deletingPathExtension
            path = (path as NSString).deletingLastPathComponent + "/\(stem) (\(counter)).\((image.name as NSString).pathExtension)"
            counter += 1
        }
        try fileManager.createDirectory(at: inside(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.copyItem(at: image.file, to: inside(path))
        let written = (path as NSString).lastPathComponent
        if written != image.name { body = body.replacingOccurrences(of: "![[\(image.name)]]", with: "![[\(written)]]") }
        names.add(path)
    }
    // The properties as written now: the Italian ones of the notes written before become English
    var properties = CallKey.englishProperties(call.properties)
    var transcript: (path: String, text: String)?
    if let words = call.transcript {
        let folder = transcriptionsFolder(forNote: notePath, map: map)
        let file = freeFileName(for: inside(folder).appendingPathComponent(
            noteFileName(call.transcriptTitle ?? "\(name) (\(language.transcriptWord))") + ".md"))
            .lastPathComponent.precomposedStringWithCanonicalMapping
        let linked = (file as NSString).deletingPathExtension
        var head: [(key: String, value: PropertyValue)] = [("tags", .raw("[\(CallKey.transcriptTag)]"))]
        head += callProperties(call.facts)
        head.append((CallKey.note.rawValue, .text("[[\(name)]]")))
        let about = language.transcriptCredit(linking: name)
        let text = settingProperties(
            "# \(linked)\n\n\(about)\n\n"
                + words.replacingOccurrences(of: #"\A# (Transcript|Trascrizione)\n+"#, with: "", options: .regularExpression),
            head)
        transcript = (folder + "/" + file, text)
        if let index = properties.firstIndex(where: { CallKey.transcript.names.contains($0.key) }) {
            properties[index] = (CallKey.transcript.rawValue, .text("[[\(linked)]]"))
        } else {
            properties.append((CallKey.transcript.rawValue, .text("[[\(linked)]]")))
        }
        body = linkingTranscript(body, transcript: linked, language: language)
    }
    if transcript == nil && !properties.contains(where: { $0.key == "notchscribe" }) {
        properties.append(("notchscribe", .text(CallKey.meetingTag)))
    }
    // The text as it was under its properties (from Notion: a blank line, as the app's notes have); the properties
    // written on their own, so a "---" line in the text is never taken for theirs
    let rest = call.folder.isEmpty && !body.hasPrefix("\n") ? "\n" + body : body
    var text = String(settingProperties("", properties).dropLast()) + rest + (rest.hasSuffix("\n") ? "" : "\n")

    if plain {
        names.add(notePath)
        if let transcript { names.add(transcript.path) }
        let scanned = NoteNames(scanning: root)
        let resolve = { (name: String) in names.resolve(name) ?? scanned.resolve(name) }
        text = plainMarkdown(text, at: notePath, keepUnknown: true, resolve: resolve)
        if let current = transcript {
            transcript?.text = plainMarkdown(current.text, at: current.path, keepUnknown: true, resolve: resolve)
        }
    }
    if let transcript {
        try fileManager.createDirectory(at: inside(transcript.path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try transcript.text.write(to: inside(transcript.path), atomically: true, encoding: .utf8)
    }
    try fileManager.createDirectory(at: note.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: note, atomically: true, encoding: .utf8)
    if createBase { CallsBase.afterSave(in: root, plain: plain) }
    return note
}

// MARK: - What was brought where

/// The calls already brought from one place to another (source id → where it went): a second run goes on from
/// there, without copies. In Application Support, `trasferimenti.json`.
public struct TransferRegister: Codable, Sendable {
    public var done: [String: [String: String]] = [:]

    public init() {}

    public static var defaultURL: URL { notchscribeSupportFolder.appendingPathComponent("trasferimenti.json") }

    public static func load(from url: URL = defaultURL) -> TransferRegister {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(TransferRegister.self, from: $0) } ?? TransferRegister()
    }

    public func save(to url: URL = defaultURL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    public func destination(of call: String, route: String) -> String? { done[route]?[call] }

    public mutating func record(_ call: String, at destination: String, route: String) {
        done[route, default: [:]][call] = destination
    }
}
