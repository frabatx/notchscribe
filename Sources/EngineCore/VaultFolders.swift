import Foundation

/// Every project folder of the vault has one for its calls' transcripts: a kind of document of its own, beside
/// the notes made from them.
public let transcriptionsFolderName = "00_Transcriptions"

/// The folders under `base` (relative to `root`), as they are on disk now: what the note's "Goes in" offers and
/// what the assistant is shown. `base` first, then its subfolders depth-first in name order; hidden folders,
/// archives and the transcripts' folder are left out.
public func folderTree(in root: URL, under base: String, depth: Int = 4, limit: Int = 120) -> [String] {
    let skipped: Set<String> = [transcriptionsFolderName.lowercased(), "_archivio", "archivio", "archive", "_archive"]
    var result: [String] = []
    func walk(_ relative: String, level: Int) {
        guard result.count < limit else { return }
        result.append(relative)
        guard level < depth else { return }
        let url = relative.isEmpty ? root : root.appendingPathComponent(relative)
        let children = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        for child in children.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            guard (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                  !skipped.contains(child.lastPathComponent.lowercased())
            else { continue }
            walk(relative.isEmpty ? child.lastPathComponent : relative + "/" + child.lastPathComponent, level: level + 1)
        }
    }
    walk(base, level: 0)
    return result
}

/// The project folder a note belongs to: the map's folder that holds it, otherwise the note's own folder.
public func projectFolder(ofNote target: String, map: ProjectMap) -> String {
    for project in map.projects {
        if let base = project.vaultFolders.first(where: { target.hasPrefix($0 + "/") }) { return base }
    }
    return (target as NSString).deletingLastPathComponent
}

/// Where a note's transcript goes: `<project folder>/00_Transcriptions`.
public func transcriptionsFolder(forNote target: String, map: ProjectMap) -> String {
    let base = projectFolder(ofNote: target, map: map)
    return base.isEmpty ? transcriptionsFolderName : base + "/" + transcriptionsFolderName
}

/// A path written by the assistant or the user made safe: inside the notes folder (no "..", no leading "/"),
/// without empty pieces or quotes and backticks around it.
public func cleanVaultPath(_ path: String) -> String {
    path.trimmingCharacters(in: CharacterSet(charactersIn: " `\"'«»\n\t"))
        .split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty && $0 != ".." && $0 != "." }
        .joined(separator: "/")
}

/// The engine's transcript as it goes in the vault: who spoke and what they said, the moments marked during the
/// call, and a link to its note; the call's facts as properties, to filter by. The engine's technical parts
/// (speaker mapping, frames, warnings) stay out. Headings and labels are written in English, as the formats are,
/// also when the engine that made it wrote them in Italian.
public func vaultTranscript(_ engine: String, note: String, facts: CallFacts, language: NoteLanguage = .english) -> String {
    let header = [TranscriptFormat.duration, TranscriptFormat.speakers].compactMap { TranscriptFormat.line($0, in: engine) }
        .map { TranscriptFormat.englishLine($0.trimmingCharacters(in: .whitespaces)) }
    func section(_ title: String) -> String? {
        guard let start = TranscriptFormat.heading(title, in: engine) else { return nil }
        let rest = engine[start.upperBound...]
        let end = rest.range(of: "\n## ")?.lowerBound ?? rest.endIndex
        return title + "\n\n" + rest[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
    }
    let about = language == .italian
        ? "Trascrizione automatica della call, fatta sul Mac da notchscribe. La nota: [[\(note)]]"
        : "Automatic transcript of the call, made on the Mac by notchscribe. The note: [[\(note)]]"
    var parts = ["# \(note) (\(language.transcriptWord))", "", about, ""]
    if !header.isEmpty { parts.append(header.joined(separator: "  \n")); parts.append("") }
    for title in [TranscriptFormat.markers, TranscriptFormat.transcript] {
        if let text = section(title) { parts.append(text.trimmingCharacters(in: .whitespacesAndNewlines)); parts.append("") }
    }
    var properties: [(key: String, value: PropertyValue)] = [("tags", .raw("[\(CallKey.transcriptTag)]"))]
    properties += callProperties(facts)
    properties.append((CallKey.note.rawValue, .text("[[\(note)]]")))
    return settingProperties(parts.joined(separator: "\n"), properties)
}

/// The note with a link to its transcript in "References" ("Riferimenti" in Italian; the section is added if the
/// note has none, in the note's language).
public func linkingTranscript(_ markdown: String, transcript: String, language: NoteLanguage = .english) -> String {
    let link = "- \(language == .italian ? "Trascrizione" : "Transcript"): [[\(transcript)]]"
    guard !markdown.contains("[[\(transcript)]]") else { return markdown }
    // First in the section's list, after the heading and its blank lines
    if let heading = markdown.range(of: #"(?m)^## (References|Riferimenti)[^\n]*\n([ \t]*\n)*"#, options: .regularExpression) {
        var text = markdown
        text.insert(contentsOf: link + "\n", at: heading.upperBound)
        return text
    }
    return markdown.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n## \(language.referencesHeading)\n\n" + link + "\n"
}

/// Where the notes of each Teams meeting were saved: the next note of the same meeting is suggested there.
public struct FolderChoices: Codable, Sendable {
    public struct Choice: Codable, Sendable, Equatable {
        public var meetings: [String]
        public var folder: String
        public var date: String
    }

    public var choices: [Choice] = []

    public init(choices: [Choice] = []) {
        self.choices = choices
    }

    public static func load(from url: URL) -> FolderChoices {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(FolderChoices.self, from: $0) } ?? FolderChoices()
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    /// The last 300 are kept.
    public mutating func record(meetings: [String], folder: String, date: String) {
        guard !meetings.isEmpty else { return }
        choices.append(Choice(meetings: meetings, folder: folder, date: date))
        if choices.count > 300 { choices.removeFirst(choices.count - 300) }
    }

    /// The folders the notes of these meetings went to, the latest first, each once. With the vault (`root`), as
    /// they are on disk now: a folder inside a sprint («NN - Sprint N…») moves to the latest sprint that already
    /// existed on the call's day (`day`, "AAAA-MM-GG"), and a folder renamed or deleted since is left out (saving
    /// there would make it again, empty).
    public func folders(for meetings: [String], limit: Int = 3, in root: URL? = nil, day: String? = nil) -> [String] {
        var result: [String] = []
        // By date, the latest first (the file is not always in order); on the same day the last written first
        let latest = choices.enumerated().sorted { ($0.element.date, $0.offset) > ($1.element.date, $1.offset) }.map(\.element)
        for choice in latest where choice.meetings.contains(where: { meetings.contains($0) }) {
            var folder = choice.folder
            if let root {
                folder = latestSprintFolder(for: folder, in: root, day: day)
                // Moved to a newer sprint, it is kept even when that sprint has no such subfolder yet
                if folder == choice.folder && !isFolder(root.appendingPathComponent(folder)) { continue }
            }
            if !result.contains(folder) { result.append(folder) }
            if result.count == limit { break }
        }
        return result
    }
}

private func isFolder(_ url: URL) -> Bool {
    var directory: ObjCBool = false
    return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
}

/// The number of a sprint's folder: 1 for «01 - Sprint 1», 0 for «00 - Sprint 0 - Refinement»; nil for any other.
public func sprintNumber(_ name: String) -> Int? {
    let pattern = try! Regex(#"^\d+\s*-\s*[Ss]print\s+(\d+)(\D|$)"#)
    guard let match = name.firstMatch(of: pattern), let number = match.output[1].substring else { return nil }
    return Int(number)
}

/// The day a folder was made ("AAAA-MM-GG", on this Mac's clock): when a sprint started.
public func creationDay(of folder: URL) -> String? {
    guard let date = (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate else { return nil }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: date)
}

/// A folder inside a sprint («…/00 - Sprint 0 - Refinement/Call») in the latest sprint beside it that already
/// existed on `day` ("AAAA-MM-GG"; any day when nil): «…/01 - Sprint 1/Call». The same folder when there is no
/// newer sprint, or none in its path.
public func latestSprintFolder(for folder: String, in root: URL, day: String?) -> String {
    var parts = folder.split(separator: "/").map(String.init)
    guard let index = parts.lastIndex(where: { sprintNumber($0) != nil }), let current = sprintNumber(parts[index]) else {
        return folder
    }
    let parent = parts[..<index].joined(separator: "/")
    let siblings = (try? FileManager.default.contentsOfDirectory(
        at: parent.isEmpty ? root : root.appendingPathComponent(parent),
        includingPropertiesForKeys: [.isDirectoryKey, .creationDateKey], options: [.skipsHiddenFiles])) ?? []
    var latest: (number: Int, name: String)?
    for sibling in siblings where isFolder(sibling) {
        guard let number = sprintNumber(sibling.lastPathComponent), number > (latest?.number ?? current) else { continue }
        // Made after the call: the call belonged to the sprint before
        if let day, let started = creationDay(of: sibling), started > day { continue }
        latest = (number, sibling.lastPathComponent)
    }
    guard let latest else { return folder }
    parts[index] = latest.name
    return parts.joined(separator: "/")
}

/// The sprints among a project's folders, with the day each one started: "`<folder>` (dal AAAA-MM-GG)".
public func sprintsWithStart(_ folders: [String], in root: URL) -> [String] {
    folders.filter { sprintNumber(($0 as NSString).lastPathComponent) != nil }.map { folder in
        "`\(folder)`" + (creationDay(of: root.appendingPathComponent(folder)).map { " (since \($0))" } ?? "")
    }
}

/// The properties a call's note gets: the call's own, and the link to its transcript.
public func noteCallProperties(_ facts: CallFacts, transcript: String?) -> [(key: String, value: PropertyValue)] {
    var properties = callProperties(facts)
    if let transcript { properties.append((CallKey.transcript.rawValue, .text("[[\(transcript)]]"))) }
    return properties
}

/// Files the transcript of a recording for a note already in the vault, as the app does when it saves a note: the
/// transcript in `<project folder>/00_Transcriptions/<note> (transcript).md` (one already there stays as it is),
/// and in the note the link in "References" and the call's properties. For the notes written by hand from a
/// recording (`notchscribe-engine nota`). Day and time come from the recording's folder ("2026-11-09 14-05-00") or
/// from `when` ("2026-09-24T10:14"). A note that is not the call's own (a proposal updated after it) gets the link
/// only (`properties: false`). `plain`: the notes folder is plain Markdown, the links are relative (`[…](….md)`).
/// Returns the transcript's file and whether it was written now.
public func filingTranscript(
    recording: URL, note: URL, vault: URL, map: ProjectMap, when: String? = nil, properties: Bool = true, plain: Bool = false,
    language: NoteLanguage = .english
) throws -> (transcript: URL, written: Bool) {
    guard let relative = relativeFilePath(note, in: vault) else { throw CocoaError(.fileWriteInvalidFileName) }
    let engine = try String(contentsOf: recording.appendingPathComponent("transcript.md"), encoding: .utf8)
    let facts = callFacts(
        transcript: engine, folderName: when.map { $0.replacingOccurrences(of: "T", with: " ").replacingOccurrences(of: ":", with: "-") }
            ?? recording.lastPathComponent, notePath: relative,
        windowTitles: (try? MeetingPackage(folder: recording).readInfo())?.meetingWindowTitles ?? [], map: map)
    let name = note.deletingPathExtension().lastPathComponent
    let transcript = vault.appendingPathComponent(transcriptionsFolder(forNote: relative, map: map))
        .appendingPathComponent("\(name) (\(language.transcriptWord)).md")
    guard let transcriptPath = relativeFilePath(transcript, in: vault) else { throw CocoaError(.fileWriteInvalidFileName) }
    var names = NoteNames()
    if plain {
        names = NoteNames(scanning: vault)
        names.add(relative)
        names.add(transcriptPath)
    }
    let written = !FileManager.default.fileExists(atPath: transcript.path)
    if written {
        var text = vaultTranscript(engine, note: name, facts: facts, language: language)
        if plain { text = plainMarkdown(text, at: transcriptPath, resolve: names.resolve) }
        try FileManager.default.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: transcript, atomically: true, encoding: .utf8)
    }
    let linked = transcript.deletingPathExtension().lastPathComponent
    let text = try String(contentsOf: note, encoding: .utf8)
    // Already linked as plain Markdown: the link is not added again
    let link = linkDestination(relativeLink(from: (relative as NSString).deletingLastPathComponent, to: transcriptPath))
    var updated = plain && text.contains("](\(link))") ? text : linkingTranscript(text, transcript: linked, language: language)
    if properties { updated = settingProperties(updated, noteCallProperties(facts, transcript: linked)) }
    if plain { updated = plainMarkdown(updated, at: relative, resolve: names.resolve) }
    // In place: the note keeps its creation date
    if updated != text { try updated.write(to: note, atomically: false, encoding: .utf8) }
    return (transcript, written)
}
