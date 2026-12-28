import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What Notion answered when it said no, in words for the user.
public struct NotionError: LocalizedError, Equatable {
    public var status: Int
    public var code: String
    public var message: String

    public init(status: Int, code: String, message: String) {
        self.status = status
        self.code = code
        self.message = message
    }

    public var errorDescription: String? {
        switch (status, code) {
        case (401, _): return "Notion doesn't accept the integration's secret: connect it again in Settings › Notes"
        case (404, _), (_, "object_not_found"):
            return "Notion can't find the database: open it in Notion, menu ••• › Connections, and add the integration"
        case (403, _), (_, "restricted_resource"):
            return "The Notion integration isn't allowed to write there (it needs to read, insert and update content)"
        case (429, _): return "Notion asks to slow down: try again in a moment"
        default: return "Notion: \(message.isEmpty ? "error \(status)" : message)"
        }
    }
}

/// A Notion integration, through its secret: the few calls the notes need. Pinned to one version of the API, so a
/// new version of Notion does not change what the app sends.
public struct NotionClient: Sendable {
    public static let version = "2026-03-11"
    private static let base = URL(string: "https://api.notion.com/v1/")!

    let token: String

    public init(token: String) {
        self.token = token
    }

    /// One call; a JSON object back. Rate limited (429): waits as Notion asks and tries again, twice at most.
    @discardableResult
    public func call(_ method: String, _ path: String, json: [String: Any]? = nil, timeout: TimeInterval = 60) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: path, relativeTo: Self.base)!, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.version, forHTTPHeaderField: "Notion-Version")
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        return try await send(request)
    }

    private func send(_ request: URLRequest, attempt: Int = 0) async throws -> [String: Any] {
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if status == 429, attempt < 2 {
            let wait = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 1
            try await Task.sleep(for: .seconds(min(wait, 10)))
            return try await send(request, attempt: attempt + 1)
        }
        guard (200..<300).contains(status) else {
            throw NotionError(status: status, code: json["code"] as? String ?? "", message: json["message"] as? String ?? "")
        }
        return json
    }

    /// The integration's name and its workspace's ("notchscribe in Work"): the secret works.
    public func me() async throws -> String {
        let user = try await call("GET", "users/me")
        let name = user["name"] as? String ?? "integration"
        let workspace = ((user["bot"] as? [String: Any])?["workspace_name"] as? String).map { " in \($0)" } ?? ""
        return name + workspace
    }

    /// The databases shared with the integration (their data sources), most recently changed first.
    public func dataSources() async throws -> [(id: String, name: String)] {
        var found: [(id: String, name: String)] = []
        var cursor: String?
        repeat {
            var body: [String: Any] = [
                "filter": ["property": "object", "value": "data_source"], "page_size": 100,
                "sort": ["timestamp": "last_edited_time", "direction": "descending"],
            ]
            if let cursor { body["start_cursor"] = cursor }
            let page = try await call("POST", "search", json: body)
            for source in page["results"] as? [[String: Any]] ?? [] {
                guard let id = source["id"] as? String else { continue }
                found.append((id, plainText(source["title"]).isEmpty ? "Untitled" : plainText(source["title"])))
            }
            cursor = page["has_more"] as? Bool == true ? page["next_cursor"] as? String : nil
        } while cursor != nil && found.count < 500
        return found
    }

    public func schema(of dataSource: String) async throws -> NotionSchema {
        let json = try await call("GET", "data_sources/\(dataSource)")
        guard let schema = NotionSchema(json: json) else {
            throw NotionError(status: 0, code: "", message: "the database has no title column")
        }
        return schema
    }

    /// Adds to the database the properties a note fills that it has not.
    public func addMissingProperties(to dataSource: String, schema: NotionSchema) async throws {
        guard !schema.missing.isEmpty else { return }
        try await call("PATCH", "data_sources/\(dataSource)", json: ["properties": schema.missingProperties])
    }

    /// Uploads a picture (at most 20 MB), under `name` (the file's own when nil); its id, to put it in a page
    /// within the hour.
    public func upload(_ file: URL, name: String? = nil) async throws -> String {
        let type = file.pathExtension.lowercased() == "png" ? "image/png" : "image/jpeg"
        // The name keeps the file's own extension, as Notion wants it to match the type
        let shown = name.map { ($0 as NSString).deletingPathExtension + "." + file.pathExtension } ?? file.lastPathComponent
        let created = try await call("POST", "file_uploads", json: [
            "mode": "single_part", "filename": shown, "content_type": type,
        ])
        guard let id = created["id"] as? String else { throw NotionError(status: 0, code: "", message: "upload not created") }
        let boundary = "notchscribe-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(shown.replacingOccurrences(of: "\"", with: ""))\"\r\nContent-Type: \(type)\r\n\r\n".utf8))
        body.append(try Data(contentsOf: file))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var request = URLRequest(url: URL(string: "file_uploads/\(id)/send", relativeTo: Self.base)!, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.version, forHTTPHeaderField: "Notion-Version")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let sent = try await send(request)
        guard sent["status"] as? String == "uploaded" else {
            throw NotionError(status: 0, code: "", message: "\(file.lastPathComponent) not uploaded (\(sent["status"] as? String ?? "?"))")
        }
        return id
    }

    /// A new page, its text in Notion's Markdown (none: an empty page): in a database (`dataSource`) with these
    /// properties, or inside another page (`parentPage`) with only its title. Its id and its address.
    public func createPage(
        dataSource: String? = nil, parentPage: String? = nil, properties: [String: Any], markdown: String? = nil
    ) async throws -> (id: String, url: URL) {
        let parent: [String: Any] = dataSource.map { ["type": "data_source_id", "data_source_id": $0] }
            ?? ["type": "page_id", "page_id": parentPage ?? ""]
        var body: [String: Any] = ["parent": parent, "properties": properties]
        if let markdown {
            body["markdown"] = markdown
            body["markdown_version"] = "v2"
        }
        let page = try await call("POST", "pages", json: body, timeout: 180)
        guard let id = page["id"] as? String, let url = (page["url"] as? String).flatMap(URL.init(string:)) else {
            throw NotionError(status: 0, code: "", message: "page created without an address")
        }
        return (id, url)
    }

    /// The pages of a database whose title is `title` (any case is not the same: Notion compares exactly).
    public func pages(in dataSource: String, titleProperty: String, titled title: String) async throws -> [String] {
        let found = try await call("POST", "data_sources/\(dataSource)/query", json: [
            "filter": ["property": titleProperty, "title": ["equals": title]], "page_size": 10,
        ])
        return (found["results"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
    }

    /// The titles of a database's pages, the ones changed last first (at most `limit`).
    public func titles(in dataSource: String, limit: Int = 200) async throws -> [String] {
        var titles: [String] = []
        var cursor: String?
        repeat {
            var body: [String: Any] = ["page_size": 100, "sorts": [["timestamp": "last_edited_time", "direction": "descending"]]]
            if let cursor { body["start_cursor"] = cursor }
            let page = try await call("POST", "data_sources/\(dataSource)/query", json: body)
            for result in page["results"] as? [[String: Any]] ?? [] {
                let properties = result["properties"] as? [String: [String: Any]] ?? [:]
                if let title = properties.values.first(where: { $0["type"] as? String == "title" }).map({ plainText($0["title"]) }),
                   !title.isEmpty {
                    titles.append(title)
                }
            }
            cursor = page["has_more"] as? Bool == true ? page["next_cursor"] as? String : nil
        } while cursor != nil && titles.count < limit
        return titles
    }

    /// The page of a database with this title, made when there is none (with `extra` properties, by name: a text
    /// for a select or a text property). Its id, and whether it was made now.
    public func page(
        in dataSource: String, schema: NotionSchema, titled title: String, extra: [String: String] = [:]
    ) async throws -> (id: String, created: Bool) {
        if let found = try await pages(in: dataSource, titleProperty: schema.title, titled: title).first { return (found, false) }
        var properties: [String: Any] = [schema.title: ["title": [richText(title)]]]
        for (name, value) in extra where !value.isEmpty {
            switch schema.types[name] {
            case "select": properties[name] = ["select": ["name": value.replacingOccurrences(of: ",", with: " ")]]
            case "rich_text": properties[name] = ["rich_text": [richText(value)]]
            default: break
            }
        }
        return (try await createPage(dataSource: dataSource, properties: properties).id, true)
    }

    /// Adds pages to a relation of a page, keeping the ones it has.
    public func relate(_ page: String, property: String, to pages: [String]) async throws {
        let current = try await call("GET", "pages/\(page)")
        let value = (current["properties"] as? [String: [String: Any]])?[property]
        let existing = (value?["relation"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        let normalized = { (id: String) in id.replacingOccurrences(of: "-", with: "").lowercased() }
        let new = pages.filter { id in !existing.contains { normalized($0) == normalized(id) } }
        guard !new.isEmpty else { return }
        try await call("PATCH", "pages/\(page)", json: [
            "properties": [property: ["relation": (existing + new).map { ["id": $0] }]],
        ])
    }

    /// More text at the end of a page.
    public func append(markdown: String, to page: String) async throws {
        try await call("PATCH", "pages/\(page)/markdown", json: [
            "markdown_version": "v2", "type": "insert_content",
            "insert_content": ["content": markdown, "position": ["type": "end"]],
        ], timeout: 180)
    }

    /// The first-level blocks of a page whose whole text is one of `texts`: text → block id.
    public func blocks(in page: String, saying texts: Set<String>) async throws -> [String: String] {
        var found: [String: String] = [:]
        var cursor: String?
        repeat {
            let list = try await call("GET", "blocks/\(page)/children?page_size=100" + (cursor.map { "&start_cursor=\($0)" } ?? ""))
            for block in list["results"] as? [[String: Any]] ?? [] {
                guard let id = block["id"] as? String, let type = block["type"] as? String,
                      let content = block[type] as? [String: Any]
                else { continue }
                let text = plainText(content["rich_text"]).trimmingCharacters(in: .whitespacesAndNewlines)
                if texts.contains(text) { found[text] = id }
            }
            cursor = list["has_more"] as? Bool == true ? list["next_cursor"] as? String : nil
        } while cursor != nil && found.count < texts.count
        return found
    }

    /// A picture already uploaded, after a block of the page (at its end when `after` is nil), with its caption.
    public func insertImage(_ upload: String, in page: String, after block: String?, caption: String? = nil) async throws {
        var image: [String: Any] = ["type": "file_upload", "file_upload": ["id": upload]]
        if let caption, !caption.isEmpty { image["caption"] = [richText(caption)] }
        var body: [String: Any] = ["children": [["object": "block", "type": "image", "image": image]]]
        if let block { body["position"] = ["type": "after_block", "after_block": ["id": block]] }
        try await call("PATCH", "blocks/\(page)/children", json: body)
    }

    public func deleteBlock(_ id: String) async throws {
        try await call("DELETE", "blocks/\(id)")
    }
}

/// The text of a Notion rich text array.
func plainText(_ value: Any?) -> String {
    (value as? [[String: Any]] ?? []).compactMap { $0["plain_text"] as? String ?? ($0["text"] as? [String: Any])?["content"] as? String }
        .joined()
}

/// A call's note on its way to Notion: what the page is made of, from a draft (the app) or from another place (the
/// converter).
public struct NotionCall: Sendable {
    public var title: String
    /// In Obsidian's style, with or without properties at the top (their tags are read)
    public var markdown: String
    public var facts: CallFacts
    public var tags: [String]
    /// The pictures `markdown` embeds, by name
    public var images: [TransferImage]
    /// The engine's transcript (or a saved one's words)
    public var transcript: String?
    /// The recording's folder on this Mac
    public var recording: String?
    public var decisions: [CallNote.Decision]

    public init(
        title: String, markdown: String, facts: CallFacts, tags: [String] = [], images: [TransferImage] = [],
        transcript: String? = nil, recording: String? = nil, decisions: [CallNote.Decision] = []
    ) {
        self.title = title
        self.markdown = markdown
        self.facts = facts
        self.tags = tags
        self.images = images
        self.transcript = transcript
        self.recording = recording
        self.decisions = decisions
    }
}

/// A call's note approved in the app, written in a Notion database (see `writeCallToNotion`): the facts from its
/// recording, the project chosen for it when the map has none. `recorder`: who records, left out of the people.
public func saveCallNoteToNotion(
    _ note: CallNote, recording: MeetingPackage, client: NotionClient, dataSource: String, map: ProjectMap,
    recorder: String = "", language: NoteLanguage = .english, linkFoundPeople: Bool = true,
    registeringProject: Bool = false, reviewed: (title: String, project: String)? = nil
) async throws -> (url: URL, problems: [String], created: [String]) {
    let title = reviewed?.title ?? (note.target as NSString).lastPathComponent.replacingOccurrences(of: #"\.md$"#, with: "", options: .regularExpression)
    let engine = try? String(contentsOf: recording.folder.appendingPathComponent("transcript.md"), encoding: .utf8)
    var facts = callFacts(
        transcript: engine ?? "", folderName: recording.folder.lastPathComponent, notePath: note.target,
        windowTitles: (try? recording.readInfo())?.meetingWindowTitles ?? [], map: map)
    // A Notion project is a name, even if it happens to match a local folder.
    let chosen = reviewed?.project ?? (note.target as NSString).deletingLastPathComponent
    if reviewed != nil && chosen.isEmpty {
        facts.project = nil
        facts.client = nil
    } else if !chosen.isEmpty {
        facts.project = chosen
        let client = map.projects.first { $0.name == chosen }?.client
        facts.client = client?.isEmpty == false ? client : nil
    }
    let call = NotionCall(
        title: title, markdown: note.markdown, facts: facts,
        images: note.images.map { TransferImage(name: ($0.to as NSString).lastPathComponent, file: recording.folder.appendingPathComponent($0.from)) },
        transcript: engine, recording: UserFolders.current.displayPath(recording.folder),
        decisions: note.decisions)
    return try await writeCallToNotion(
        call, client: client, dataSource: dataSource, map: map, recorder: recorder, language: language,
        linkFoundPeople: linkFoundPeople, registeringProject: registeringProject)
}

/// A call's note written in a Notion database: the page with the properties and the text, the pictures in their
/// places, the transcript as a page inside it. When the database links projects, people and decisions (relations),
/// their pages are found by name, or made, and linked; the people who spoke are linked to the project too. Once the
/// note's page is there nothing is thrown any more (writing again would make a second page): what went wrong after
/// it is in `problems`. `recorder`: who records, left out of the people. `linkFoundPeople` false: only the people
/// whose page is made now are linked to the project, the pages that were there stay as they were (the guide's
/// example). Returns the note's address and the pages of projects and people made for it (not found).
public func writeCallToNotion(
    _ call: NotionCall, client: NotionClient, dataSource: String, map: ProjectMap, recorder: String = "",
    language: NoteLanguage = .english, linkFoundPeople: Bool = true, registeringProject: Bool = false
) async throws -> (url: URL, problems: [String], created: [String]) {
    let schema = try await client.schema(of: dataSource)
    if registeringProject && !schema.supportsProjectRegistration {
        throw NotionError(status: 0, code: "", message: "The Project relation or select field is no longer available. Check Settings → Notes.")
    }
    let title = call.title
    let facts = call.facts
    let people = facts.people.filter { recorder.isEmpty || !sameName($0, recorder) }
    var text = notionNoteText(call.markdown)
    if text.tags.isEmpty { text.tags = call.tags }

    // The pictures first: a note that cannot show them is not written
    var uploads: [String?] = []
    for name in text.images {
        let file = call.images.first { $0.name == name }?.file
        if let file, FileManager.default.fileExists(atPath: file.path) {
            uploads.append(try await client.upload(file, name: name))
        } else {
            uploads.append(nil)
        }
    }

    // Project and people as pages of their databases, when the note's database links them
    var related: [String: [String]] = [:]
    var made: [String] = []
    var project: String?
    if let projects = schema.related("progetto"), let name = facts.project {
        let target = try await client.schema(of: projects)
        let known = map.projects.first { $0.name == name }
        let found = try await client.page(
            in: projects, schema: target, titled: name,
            // The columns of the structure built in English, and of the one built before in Italian
            extra: ["Client": facts.client ?? "", "Tag": known?.tag ?? "", "Cliente": facts.client ?? "", "Etichetta": known?.tag ?? ""])
        project = found.id
        if found.created { made.append(found.id) }
        related["progetto"] = [found.id]
    }
    if let persons = schema.related("partecipanti"), !people.isEmpty {
        let target = try await client.schema(of: persons)
        var pages: [String] = []
        for person in people {
            let found = try await client.page(in: persons, schema: target, titled: person)
            pages.append(found.id)
            if found.created { made.append(found.id) }
        }
        related["partecipanti"] = pages
    }

    let page = try await client.createPage(
        dataSource: dataSource,
        properties: schema.page(
            title: title, facts: facts, tags: text.tags, recording: call.recording, related: related),
        markdown: text.markdown)
    var problems: [String] = []
    let placeholders = (0..<text.images.count).map(NotionNoteText.placeholder)
    do {
        let blocks = placeholders.isEmpty ? [:] : try await client.blocks(in: page.id, saying: Set(placeholders))
        for (index, placeholder) in placeholders.enumerated() {
            let block = blocks[placeholder]
            if let upload = uploads[index] {
                // The picture's name, as the assistant chose it, is its caption
                let caption = (text.images[index] as NSString).deletingPathExtension
                try await client.insertImage(upload, in: page.id, after: block, caption: caption)
            }
            if let block { try await client.deleteBlock(block) }
        }
    } catch {
        problems.append("pictures not put in their places (\(error.localizedDescription))")
    }

    // The people of the call belong to its project
    if let project, let persons = related["partecipanti"].map({ found in linkFoundPeople ? found : found.filter { made.contains($0) } }),
       !persons.isEmpty, let persons_ = schema.related("partecipanti") {
        do {
            let target = try await client.schema(of: persons_)
            if let link = target.relation(named: ["progetti", "progetto", "projects", "project"]) {
                for person in persons { try await client.relate(person, property: link.name, to: [project]) }
            }
        } catch {
            problems.append("people not linked to the project (\(error.localizedDescription))")
        }
    }

    // The decisions as rows of their database, linked to the call and its project
    if !call.decisions.isEmpty, let link = schema.relation(named: ["decisioni", "decisions"]) {
        do {
            let target = try await client.schema(of: link.dataSource)
            for decision in call.decisions {
                var properties: [String: Any] = [target.title: ["title": [richText(decision.title)]]]
                if let back = target.relations.first(where: { $0.value.replacingOccurrences(of: "-", with: "") == dataSource.replacingOccurrences(of: "-", with: "") }) {
                    properties[back.key] = ["relation": [["id": page.id]]]
                }
                if let project, let projectLink = target.relation(named: ["progetto", "project"]) {
                    properties[projectLink.name] = ["relation": [["id": project]]]
                }
                if let state = target.types.first(where: { ["status", "stato"].contains($0.key.lowercased()) && $0.value == "select" })?.key {
                    properties[state] = ["select": ["name": NotionStructure.decisionOption(decision.status, among: target.options[state] ?? [])]]
                }
                if let detail = decision.detail, !detail.isEmpty,
                   let field = target.types.first(where: { ["dettagli", "details"].contains($0.key.lowercased()) && $0.value == "rich_text" })?.key {
                    properties[field] = ["rich_text": [richText(detail)]]
                }
                _ = try await client.createPage(dataSource: link.dataSource, properties: properties)
            }
        } catch {
            problems.append("not all decisions saved (\(error.localizedDescription))")
        }
    }

    if let engine = call.transcript {
        do {
            let chunks = notionChunks(notionTranscriptText(engine, language: language))
            if let first = chunks.first {
                let transcript = try await client.createPage(
                    parentPage: page.id, properties: ["title": ["title": [richText("\(title) (\(language.transcriptWord))")]]], markdown: first)
                for chunk in chunks.dropFirst() { try await client.append(markdown: chunk, to: transcript.id) }
            }
        } catch {
            problems.append("transcript not saved to Notion (\(error.localizedDescription)): it stays in the recording's folder")
        }
    }
    return (page.url, problems, made)
}
