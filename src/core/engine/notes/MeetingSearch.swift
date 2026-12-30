import Foundation

/// A read-only query on the configured notes directory. No credentials, assistant,
/// recording packages or separate index are involved.
public struct MeetingSearch: Decodable, Sendable {
    private let from, through, project, person, query: String?
    private let unassigned, transcripts: Bool?
    private let limit, offset: Int?

    struct Match: Encodable {
        let note, date: String
        let project: String?
        let participants: [String]
        let transcript, excerpt: String?
        let quotes: [CaptionLine]
    }
    struct Page: Encodable {
        let total, skipped, missingTranscripts: Int
        let results: [Match]
    }

    private static func folded(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    // A long turn can mention the search term close to its end. Return the
    // matching passage and mark truncation instead of quoting an unrelated prefix.
    private static func passage(_ text: String, around needle: String, length: Int) -> String? {
        guard let hit = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive],
                                   locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        let start = text.index(hit.lowerBound, offsetBy: -min(100, max(0, length - needle.count)),
                               limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(start, offsetBy: length, limitedBy: text.endIndex) ?? text.endIndex
        return (start == text.startIndex ? "" : "…") + text[start..<end] + (end == text.endIndex ? "" : "…")
    }

    public static func response(_ input: Data, settings: SharedSettings) throws -> Data {
        guard input.count <= 16_384, settings.destination.isFolder,
              let object = try JSONSerialization.jsonObject(with: input) as? [String: Any],
              Set(object.keys).isSubset(of: ["from", "through", "project", "person", "query", "unassigned", "transcripts", "limit", "offset"])
        else { throw CocoaError(.fileReadCorruptFile) }
        let request = try JSONDecoder().decode(Self.self, from: input)
        let page = try request.search(in: settings.notes)
        return try JSONEncoder().encode(page)
    }

    func search(in root: URL) throws -> Page {
        let start = from ?? "0001-01-01", end = through ?? "9999-12-31"
        let size = limit ?? 20, skip = offset ?? 0
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "yyyy-MM-dd"
        for value in [from, through].compactMap({ $0 }) {
            guard let date = format.date(from: value), format.string(from: date) == value else { throw CocoaError(.fileReadCorruptFile) }
        }
        let needle = Self.folded(query ?? "")
        guard start <= end, (1...50).contains(size), skip >= 0, project == nil || unassigned != true,
              needle.count <= 400, transcripts != true || !needle.isEmpty else { throw CocoaError(.fileReadCorruptFile) }

        let files = try ArchiveFiles(in: root)
        let participant = person.map(Self.folded)
        let projectName = project.map(Self.folded)
        var matches: [Match] = []
        var skipped = files.skipped, missing = 0
        for path in files.paths where !path.split(separator: "/").contains("00_Transcriptions") {
            guard let text = files.markdown(path, meetingOnly: true) else { skipped += 1; continue }
            guard text.hasPrefix("---\n") else { continue }
            let (fields, body) = parseProperties(text)
            let call = TransferCall(id: path, title: "", folder: "", properties: fields, body: body)
            let link = call.text("transcript")
            guard link != nil || call.text("notchscribe") == CallKey.meetingTag else { continue }
            let facts = call.facts
            let prefix = String((path as NSString).lastPathComponent.prefix(10))
            let day = facts.date.isEmpty ? (format.date(from: prefix) == nil ? "" : prefix) : facts.date
            if (from != nil || through != nil) && !(start...end).contains(day) { continue }
            let label = Self.folded(facts.project ?? "")
            if unassigned == true && !label.isEmpty { continue }
            if let projectName, projectName != label { continue }
            if let participant, !facts.people.contains(where: { Self.folded($0).contains(participant) }) { continue }

            let transcript = link.flatMap { files.resolve($0, from: path) }
            let title = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            let excerpt = needle.isEmpty ? nil : body.split(separator: "\n").lazy.compactMap {
                Self.passage(String($0), around: needle, length: 400)
            }.first
            let inNote = needle.isEmpty || Self.folded(title).contains(needle) || excerpt != nil
            var quotes: [CaptionLine] = []
            if transcripts == true {
                if let transcript, let content = files.markdown(transcript) {
                    let speech = LiveCall.transcriptLines(content)
                    if speech.isEmpty { missing += 1 }
                    for line in speech where line.time.isFinite {
                        guard let passage = Self.passage(line.text, around: needle, length: 600) else { continue }
                        quotes.append(CaptionLine(time: line.time, speaker: line.speaker, text: passage))
                        if quotes.count == 3 { break }
                    }
                } else { missing += 1 }
            }
            guard inNote || !quotes.isEmpty else { continue }
            matches.append(Match(note: path, date: call.text("date") ?? day, project: facts.project,
                                 participants: facts.people, transcript: transcript, excerpt: excerpt,
                                 quotes: quotes))
        }
        matches.sort { $0.date == $1.date ? $0.note < $1.note : $0.date > $1.date }
        return Page(total: matches.count, skipped: skipped, missingTranscripts: missing,
                    results: Array(matches.dropFirst(skip).prefix(size)))
    }
}

/// Resolve links against real Markdown files below this root. Never follow a
/// symlink, an external path or an ambiguous bare filename from another project.
private struct ArchiveFiles {
    let root: URL
    var paths = Set<String>()
    var transcripts: [String: [String]] = [:]
    var skipped = 0

    init(in folder: URL) throws {
        root = folder.standardizedFileURL.resolvingSymlinksInPath()
        guard (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        var errors = 0
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in errors += 1; return true })
        else { throw CocoaError(.fileReadNoSuchFile) }
        for case let file as URL in files where file.pathExtension.lowercased() == "md" {
            guard let flags = try? file.resourceValues(forKeys: keys), flags.isRegularFile == true, flags.isSymbolicLink != true,
                  let path = relativeFilePath(file, in: root) else { errors += 1; continue }
            paths.insert(path)
            if path.split(separator: "/").contains("00_Transcriptions") {
                transcripts[file.lastPathComponent, default: []].append(path)
            }
        }
        skipped = errors
    }

    // Inspect only the opening block of unrelated Markdown. Empty means it isn't
    // a call, nil means an unreadable or oversized file that should be reported.
    func markdown(_ path: String, meetingOnly: Bool = false) -> String? {
        let file = root.appendingPathComponent(path)
        guard paths.contains(path), relativeFilePath(file.resolvingSymlinksInPath(), in: root) != nil,
              let bytes = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        do {
            var data = Data()
            if meetingOnly {
                data = try handle.read(upToCount: 4096) ?? Data()
                let start = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
                guard start.hasPrefix("---\n") else { return "" }
                if let end = start.range(of: "\n---\n") {
                    let head = start[..<end.lowerBound]
                    if !head.contains("\ntranscript:") && !head.contains("\ntrascrizione:") &&
                       !head.contains("\nnotchscribe:") { return "" }
                }
            }
            guard bytes <= 8 * 1024 * 1024 else { return nil }
            if bytes > data.count { data.append(try handle.readToEnd() ?? Data()) }
            return String(data: data, encoding: .utf8)?.replacingOccurrences(of: "\r\n", with: "\n")
        } catch { return nil }
    }

    func resolve(_ link: String, from note: String) -> String? {
        let wiki = link.hasPrefix("[[") && link.hasSuffix("]]")
        var name = wiki ? String(link.dropFirst(2).dropLast(2).prefix { $0 != "|" && $0 != "#" }) : link
        guard !name.isEmpty, !name.contains("\\"), !name.hasPrefix("/"), !name.contains(":") else { return nil }
        if !name.hasSuffix(".md") { name += ".md" }
        let parent = root.appendingPathComponent(note).deletingLastPathComponent()
        if !wiki || name.contains("/") {
            let file = (wiki ? root : parent).appendingPathComponent(name).standardizedFileURL
            guard let path = relativeFilePath(file, in: root), paths.contains(path),
                  path.split(separator: "/").contains("00_Transcriptions") else { return nil }
            return path
        }
        let candidates = transcripts[name] ?? []
        if candidates.count == 1 { return candidates.first }
        for directory in [parent, parent.deletingLastPathComponent()] {
            let local = directory.appendingPathComponent("00_Transcriptions").appendingPathComponent(name)
            if let path = relativeFilePath(local, in: root), candidates.contains(path) { return path }
        }
        return nil
    }
}
