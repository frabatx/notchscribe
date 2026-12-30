import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - Notion's Markdown back to Obsidian's

/// A page's text as Notion gives it (Markdown "v2", with its own tags) in Obsidian's style: the callouts and the
/// closed sections become plain paragraphs and headings, the formatting tags become Markdown, the mentions their
/// labels, the child pages go away (the transcript is read apart), the pictures become `![[name]]`. `pictures`:
/// the name each picture gets, in order (its caption, or "<title> image N" in the notes language); returns them with
/// their addresses.
public func obsidianMarkdown(
    fromNotion markdown: String, title: String, language: NoteLanguage = .english
) -> (markdown: String, pictures: [(name: String, source: String)]) {
    var text = markdown
    // Blocks spread over lines: child pages away; toggles with a heading become headings; callouts and quotes keep
    // their text
    text = text.replacingOccurrences(of: #"(?s)<page\b[^>]*>.*?</page>"#, with: "", options: .regularExpression)
    text = text.replacingOccurrences(of: #"(?s)<unknown\b[^>]*/>"#, with: "", options: .regularExpression)
    let toggle = try! NSRegularExpression(pattern: #"(?s)<toggle heading="h([1-4])"[^>]*>\n?(.*?)\n(.*?)</toggle>"#)
    while let match = toggle.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
          let whole = Range(match.range, in: text), let level = Range(match.range(at: 1), in: text),
          let heading = Range(match.range(at: 2), in: text), let body = Range(match.range(at: 3), in: text) {
        let hashes = String(repeating: "#", count: Int(text[level]) ?? 2)
        text.replaceSubrange(whole, with: "\(hashes) \(text[heading].trimmingCharacters(in: .whitespaces))\n\(text[body])")
    }
    text = text.replacingOccurrences(of: #"(?m)^[ \t]*</?(callout|quote|toggle|columns|column|tabs|tab)\b[^>\n]*>[ \t]*\n?"#, with: "", options: .regularExpression)

    // The pictures, in order
    var pictures: [(name: String, source: String)] = []
    // The caption may be on a line of its own: «<image source="…">\nCaption\n</image>»
    let image = try! NSRegularExpression(pattern: #"<image\b[^>]*\bsource="([^"]*)"[^>]*>([\s\S]*?)</image>|<image\b[^>]*\bsource="([^"]*)"[^>]*/>|!\[([^\]\n]*)\]\(([^)\s]+)\)"#)
    var result = ""
    var last = text.startIndex
    for match in image.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
        guard let whole = Range(match.range, in: text) else { continue }
        let part = { (i: Int) in Range(match.range(at: i), in: text).map { String(text[$0]) } }
        let source = part(1) ?? part(3) ?? part(5) ?? ""
        let caption = (part(2) ?? part(4) ?? "").replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let ext = URL(string: source).map { $0.pathExtension.lowercased() }.flatMap { ["png", "gif", "webp", "jpeg", "jpg"].contains($0) ? $0 : nil } ?? "jpg"
        var name = caption.isEmpty ? "\(title) \(language.imageWord) \(pictures.count + 1)" : caption
        name = name.replacingOccurrences(of: #"[/\\:\*\?"<>\|\[\]#\^]"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        if (name as NSString).pathExtension.isEmpty || !["png", "gif", "webp", "jpeg", "jpg"].contains((name as NSString).pathExtension.lowercased()) {
            name += ".\(ext)"
        }
        while pictures.contains(where: { $0.name == name }) { name = (name as NSString).deletingPathExtension + " 2." + ext }
        pictures.append((name, source))
        result += text[last..<whole.lowerBound] + "![[\(name)]]"
        last = whole.upperBound
    }
    text = result + text[last...]

    // Inline: formatting, mentions, dates, line breaks
    let inline: [(String, String)] = [
        (#"<b>(.*?)</b>"#, "**$1**"), (#"<strong>(.*?)</strong>"#, "**$1**"), (#"<i>(.*?)</i>"#, "*$1*"),
        (#"<em>(.*?)</em>"#, "*$1*"), (#"<s>(.*?)</s>"#, "~~$1~~"), (#"<code>(.*?)</code>"#, "`$1`"),
        (#"</?u>"#, ""), (#"<span\b[^>]*>"#, ""), (#"</span>"#, ""),
        (#"<mention\b[^>]*>(.*?)</mention>"#, "$1"), (#"<mention\b[^>]*/>"#, ""),
        (#"<date\b[^>]*\bstart="([^"]*)"[^>]*/>"#, "$1"),
        (#"<br\s*/?>"#, "  \n"), (#"(?m)\\$"#, "  "), (#"(?m)^<p\s*/>$"#, ""),
        (#"\\([\[\]])"#, "$1"),
    ]
    for (pattern, template) in inline {
        text = text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
    }
    text = text.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    return ("# \(title)\n\n" + text + "\n", pictures)
}

/// A transcript page's text (as `notionTranscriptText` wrote it, read back through `obsidianMarkdown(fromNotion:)`)
/// with the words of each turn on the engine's ": " line again.
public func transcriptFromNotion(_ markdown: String) -> String {
    var text = markdown.replacingOccurrences(of: #"\A# [^\n]*\n+"#, with: "", options: .regularExpression)
    text = text.replacingOccurrences(of: #"(?m)^(\*\*[^*\n]+\*\* \[[^\]\n]+\])[ \t]*\n(?!: )"#, with: "$1\n: ", options: .regularExpression)
    return transcriptWords(text)
}

// MARK: - Reading a Notion database

extension NotionClient {
    /// The pages of a database (its data source), as many as there are.
    func allPages(in dataSource: String) async throws -> [[String: Any]] {
        var pages: [[String: Any]] = []
        var cursor: String?
        repeat {
            var body: [String: Any] = ["page_size": 100]
            if let cursor { body["start_cursor"] = cursor }
            let found = try await call("POST", "data_sources/\(dataSource)/query", json: body)
            pages += found["results"] as? [[String: Any]] ?? []
            cursor = found["has_more"] as? Bool == true ? found["next_cursor"] as? String : nil
        } while cursor != nil
        return pages
    }

    func pageMarkdown(_ page: String) async throws -> String {
        try await call("GET", "pages/\(page)/markdown?markdown_version=v2", timeout: 120)["markdown"] as? String ?? ""
    }

    /// A page's first-level blocks: its child pages (id and title) and the addresses of its pictures, in order.
    func children(of page: String) async throws -> (pages: [(id: String, title: String)], pictures: [String]) {
        var pages: [(id: String, title: String)] = []
        var pictures: [String] = []
        var cursor: String?
        repeat {
            let list = try await call("GET", "blocks/\(page)/children?page_size=100" + (cursor.map { "&start_cursor=\($0)" } ?? ""))
            for block in list["results"] as? [[String: Any]] ?? [] {
                guard let id = block["id"] as? String, let type = block[("type")] as? String else { continue }
                if type == "child_page", let title = (block["child_page"] as? [String: Any])?["title"] as? String {
                    pages.append((id, title))
                } else if type == "image", let image = block["image"] as? [String: Any] {
                    let kind = image["type"] as? String ?? ""
                    if let url = (image[kind] as? [String: Any])?["url"] as? String { pictures.append(url) }
                }
            }
            cursor = list["has_more"] as? Bool == true ? list["next_cursor"] as? String : nil
        } while cursor != nil
        return (pages, pictures)
    }

    func title(of page: String) async throws -> String {
        let found = try await call("GET", "pages/\(page)")
        let properties = found["properties"] as? [String: [String: Any]] ?? [:]
        return properties.values.first { $0["type"] as? String == "title" }.map { plainText($0["title"]) } ?? ""
    }
}

/// "2026-11-24T12:30:00.000Z" in this Mac's time, as the notes write it: "2026-11-24T13:30"; a day stays a day.
public func noteDate(fromNotion value: String, timeZone: TimeZone = .current) -> String {
    guard value.count > 10 else { return value }
    let parser = ISO8601DateFormatter()
    parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let plain = ISO8601DateFormatter()
    guard let date = parser.date(from: value) ?? plain.date(from: value) else { return String(value.prefix(16)) }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
    return formatter.string(from: date)
}

/// The titles of related pages (projects, people), asked once
private final class TitleCache: @unchecked Sendable {
    var titles: [String: String] = [:]
}

/// The calls of a Notion database, read into the transfer's shape: the properties from its columns (projects and
/// people by their pages' titles), the text, the pictures downloaded into `pictures`, the transcript from its page
/// inside. `listOnly`: only titles, dates and minutes, without opening the pages (to count them). `language`: the
/// notes language, for the names of the pictures without a caption.
public func readCalls(
    fromNotion dataSource: String, client: NotionClient, pictures: URL, listOnly: Bool = false,
    language: NoteLanguage = .english
) async throws -> [TransferCall] {
    let schema = try await client.schema(of: dataSource)
    let cache = TitleCache()
    var calls: [TransferCall] = []
    for page in try await client.allPages(in: dataSource) where page["in_trash"] as? Bool != true {
        if let call = try await notionCall(
            page, schema: schema, client: client, pictures: pictures, listOnly: listOnly, cache: cache, language: language) {
            calls.append(call)
        }
    }
    return calls
}

/// One call of a Notion database, read whole (its page by id).
public func readCall(
    fromNotionPage id: String, dataSource: String, client: NotionClient, pictures: URL, language: NoteLanguage = .english
) async throws -> TransferCall? {
    let schema = try await client.schema(of: dataSource)
    let page = try await client.call("GET", "pages/\(id)")
    return try await notionCall(
        page, schema: schema, client: client, pictures: pictures, listOnly: false, cache: TitleCache(), language: language)
}

private func notionCall(
    _ page: [String: Any], schema: NotionSchema, client: NotionClient, pictures: URL, listOnly: Bool, cache: TitleCache,
    language: NoteLanguage
) async throws -> TransferCall? {
    func names(_ value: [String: Any]) async throws -> [String] {
        switch value["type"] as? String {
        case "relation":
            var found: [String] = []
            for item in value["relation"] as? [[String: Any]] ?? [] {
                guard let id = item["id"] as? String else { continue }
                if cache.titles[id] == nil { cache.titles[id] = try await client.title(of: id) }
                if let title = cache.titles[id], !title.isEmpty { found.append(title) }
            }
            return found
        case "select": return ((value["select"] as? [String: Any])?["name"] as? String).map { [$0] } ?? []
        case "multi_select": return (value["multi_select"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        case "rich_text":
            let text = plainText(value["rich_text"])
            return text.isEmpty ? [] : [text]
        case "rollup":
            let items = (value["rollup"] as? [String: Any])?["array"] as? [[String: Any]] ?? []
            var found: [String] = []
            for item in items { found += try await names(item) }
            return found
        default: return []
        }
    }
    guard let id = page["id"] as? String else { return nil }
    let columns = page["properties"] as? [String: [String: Any]] ?? [:]
    let title = columns[schema.title].map { plainText($0["title"]) } ?? "Untitled"
    var properties: [(key: String, value: PropertyValue)] = []
    if let name = schema.property("tags")?.name, let value = columns[name] {
        let tags = try await names(value)
        if !tags.isEmpty { properties.append(("tags", .raw("[" + tags.joined(separator: ", ") + "]"))) }
    }
    if let name = schema.property("data")?.name, let start = (columns[name]?["date"] as? [String: Any])?["start"] as? String {
        properties.append((CallKey.date.rawValue, .raw(noteDate(fromNotion: start))))
    }
    if let name = schema.property("minuti")?.name, let minutes = columns[name]?["number"] as? Double {
        properties.append((CallKey.minutes.rawValue, .raw(String(Int(minutes)))))
    }
    var call = TransferCall(id: id, title: title, folder: "", properties: properties, body: "# \(title)\n")
    guard !listOnly else { return call }
    for (key, list) in [("progetto", false), ("cliente", false), ("partecipanti", true), ("riunione", false)] {
        // The client is often a rollup of the project's ("Client" in the structure the app makes): read by any of
        // its names, in English or in Italian, whatever its type
        let aliases = NotionSchema.wanted.first { $0.key == key }?.names ?? [key]
        let column = schema.property(key)?.name
            ?? aliases.lazy.compactMap { alias in schema.types.keys.first { $0.lowercased() == alias } }.first
        guard let column, let value = columns[column] else { continue }
        let found = try await names(value)
        guard !found.isEmpty else { continue }
        call.properties.append((CallKey.english(key), list ? .list(found) : .text(found[0])))
    }
    let content = try await client.children(of: id)
    let converted = obsidianMarkdown(fromNotion: try await client.pageMarkdown(id), title: title, language: language)
    call.body = converted.markdown
    let folder = pictures.appendingPathComponent(id)
    for (index, picture) in converted.pictures.enumerated() {
        // The text's own address when it is one, otherwise the block's (signed, for an hour)
        let source = picture.source.hasPrefix("http") ? picture.source : content.pictures[safe: index]
        guard let source, let url = URL(string: source),
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200
        else {
            call.problems.append("picture \(picture.name) not downloaded from Notion: the note is without it")
            continue
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(picture.name)
        try data.write(to: file)
        call.images.append(TransferImage(name: picture.name, file: file))
    }
    if let transcript = content.pages.first(where: { $0.title.hasSuffix("(transcript)") || $0.title.hasSuffix("(trascrizione)") }) {
        let words = obsidianMarkdown(
            fromNotion: try await client.pageMarkdown(transcript.id), title: transcript.title, language: language)
        call.transcript = transcriptFromNotion(words.markdown)
    }
    return call
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

// MARK: - From one place to another

/// Where calls are, or go: a notes folder (an Obsidian vault, or plain Markdown) or a Notion database.
public enum TransferPlace: Equatable, Sendable {
    case folder(URL, plain: Bool)
    case notion(String)

    /// In the register: the route between two places
    public var key: String {
        switch self {
        case .folder(let url, let plain): "\(plain ? "cartella" : "obsidian"):\(url.standardizedFileURL.path)"
        case .notion(let id): "notion:\(id)"
        }
    }

    public var name: String {
        switch self {
        case .folder(let url, let plain): "\(plain ? "Markdown folder" : "Obsidian vault") \(UserFolders.current.displayPath(url))"
        case .notion: "Notion"
        }
    }
}

public struct TransferProgress: Sendable, Equatable {
    public var total = 0
    public var done = 0
    /// Brought already, another time
    public var skipped = 0
    public var failed: [String] = []
    /// The call being brought now
    public var current: String?

    public init() {}
}

/// Brings the calls from one place to another: each one copied, never touching where it comes from; the ones
/// brought another time skipped (the register), so a stopped run goes on where it was. `dryRun`: counts only.
/// `progress` is told after each call. Returns the last progress.
/// A call picked by the user: by its title (a piece of it, whatever the case and the accents), by its path in the
/// folder, or by its Notion page (the address, or the id with or without dashes). A blank pick matches nothing, never
/// everything.
public func callMatches(_ call: TransferCall, _ wanted: String) -> Bool {
    let wanted = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !wanted.isEmpty else { return false }
    let isID = { (text: String) in text.count == 32 && text.allSatisfy(\.isHexDigit) }
    let plainID = wanted.replacingOccurrences(of: "-", with: "").lowercased()
    // In an address the id is the end of the path: «…/2026-11-25-Stand-up-…-a1b2c3d4e5f64a7b8c9d0e1f2a3b4c5d?pvs=4»
    let path = String(wanted.split(separator: "?").first ?? "")
    let addressID = path.split(whereSeparator: { $0 == "/" || $0 == "-" }).last.map { $0.lowercased() } ?? ""
    for id in [plainID, addressID] where isID(id) {
        return call.id.replacingOccurrences(of: "-", with: "").lowercased() == id
    }
    let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
    return call.title.range(of: wanted, options: options) != nil || call.id.range(of: wanted, options: options) != nil
}

public func transferCalls(
    from source: TransferPlace, to destination: TransferPlace, client: NotionClient?, map: ProjectMap,
    attachments: String, inbox: String, recorder: String, register registerURL: URL = TransferRegister.defaultURL,
    dryRun: Bool = false, limit: Int? = nil, only: String? = nil, folders: FolderChoices = FolderChoices(),
    language: NoteLanguage = .english, createBase: Bool = true, progress: @Sendable (TransferProgress) async -> Void
) async throws -> TransferProgress {
    let route = "\(source.key)→\(destination.key)"
    var register = TransferRegister.load(from: registerURL)
    let pictures = FileManager.default.temporaryDirectory.appendingPathComponent("notchscribe-" + UUID().uuidString)
    var state = TransferProgress()
    defer { try? FileManager.default.removeItem(at: pictures) }

    // The list first (for Notion without opening the pages): what is there, what was brought already
    var calls: [TransferCall]
    switch source {
    case .folder(let url, let plain): calls = readCalls(from: url, plain: plain, map: map)
    case .notion(let id):
        guard let client else { throw NotionError(status: 401, code: "", message: "") }
        calls = try await readCalls(fromNotion: id, client: client, pictures: pictures, listOnly: true, language: language)
    }
    if let only { calls = calls.filter { callMatches($0, only) } }
    state.total = calls.count
    let pending = calls.filter { register.destination(of: $0.id, route: route) == nil }
    state.skipped = calls.count - pending.count
    await progress(state)
    if dryRun { return state }

    for var call in pending.prefix(limit ?? pending.count) {
        try Task.checkCancellation()
        state.current = call.title
        await progress(state)
        do {
            if case .notion(let id) = source, let client {
                // The whole page now, one at a time (its pictures' addresses last an hour)
                call = try await readCall(
                    fromNotionPage: call.id, dataSource: id, client: client, pictures: pictures, language: language) ?? call
            }
            let written: String
            switch destination {
            case .folder(let url, let plain):
                written = try writeCall(
                    call, to: url, plain: plain, attachments: attachments, inbox: inbox, map: map, folders: folders,
                    language: language, createBase: createBase && state.done == 0).path
            case .notion(let id):
                guard let client else { throw NotionError(status: 401, code: "", message: "") }
                let page = try await writeCallToNotion(
                    NotionCall(
                        title: call.title, markdown: call.body, facts: call.facts,
                        // The Italian tags of the notes written before (riunione, trascrizione) in English
                        tags: call.list("tags").map(CallKey.englishTag),
                        images: call.images, transcript: call.transcript),
                    client: client, dataSource: id, map: map, recorder: recorder, language: language)
                written = page.url.absoluteString
                for problem in page.problems { state.failed.append("\(call.title): \(problem)") }
            }
            for problem in call.problems { state.failed.append("\(call.title): \(problem)") }
            register.record(call.id, at: written, route: route)
            try register.save(to: registerURL)
            state.done += 1
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            state.failed.append("\(call.title): \(error.localizedDescription)")
        }
        state.current = nil
        await progress(state)
    }
    return state
}
