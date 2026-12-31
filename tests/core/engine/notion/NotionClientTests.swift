import ApplicationCore
import EngineCore
import Foundation
import Testing

/// A pretend Notion: answers the client's calls and keeps them, to check what the app sends and in which order.
final class FakeNotion: URLProtocol {
    struct Call {
        var method: String
        var path: String
        var json: [String: Any]
        var headers: [String: String]
    }

    nonisolated(unsafe) static var calls: [Call] = []
    /// "METHOD path" (path without "/v1/" and the query) → the answer
    nonisolated(unsafe) static var answers: [String: (Int, [String: Any])] = [:]
    /// Answers given once each, in order, before `answers` (the same call answered differently each time)
    nonisolated(unsafe) static var queued: [String: [(Int, [String: Any])]] = [:]

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "api.notion.com" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                body.append(buffer, count: count)
            }
            stream.close()
        }
        let path = String(request.url!.path.dropFirst("/v1/".count))
        let method = request.httpMethod ?? "GET"
        Self.calls.append(Call(
            method: method, path: path,
            json: (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:],
            headers: request.allHTTPHeaderFields ?? [:]))
        let key = "\(method) \(path)"
        let (status, json) = Self.queued[key].flatMap { $0.isEmpty ? nil : Self.queued[key]!.removeFirst() }
            ?? Self.answers[key] ?? (404, ["object": "error", "code": "object_not_found", "message": "?"])
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: json))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite(.serialized) struct NotionClientTests {
    @Test func callViewsOnlyAddMissingNamesOnTheSelectedDataSource() async throws {
        URLProtocol.registerClass(FakeNotion.self)
        defer { URLProtocol.unregisterClass(FakeNotion.self) }
        let client = NotionClient(token: "sample")
        FakeNotion.calls = []
        FakeNotion.answers = [
            "GET data_sources/calls": (200, ["parent": ["database_id": "workspace-db"], "properties": [
                "Title": ["type": "title"], "Data": ["type": "date"],
                "Progetto": ["id": "p1", "type": "relation", "relation": ["data_source_id": "projects"]]
            ]]),
            "GET views/dashboard": (200, ["name": "By project", "type": "dashboard"]),
            "GET views/original": (200, ["data_source_id": "calls", "name": "ALL CALLS"]),
            "POST views": (200, ["id": "added"]),
        ]
        FakeNotion.queued = ["GET views": [
            (200, ["results": [["id": "original"], ["id": "dashboard"]], "next_cursor": "next+page", "has_more": true]),
            (200, ["results": [["name": "No project", "data_source_id": "other"]]]),
            (200, ["results": ["All calls", "By project", "No project"].map { ["name": $0, "data_source_id": "calls"] }])
        ]]
        let added = try await client.createCallViews(in: "calls")
        #expect(added == ["By project", "No project"])
        let again = try await client.createCallViews(in: "calls")
        #expect(again.isEmpty)
        let writes = FakeNotion.calls.filter { $0.method != "GET" }
        #expect(writes.count == 2)
        for write in writes {
            #expect(write.method == "POST" && write.path == "views")
            #expect(write.json["database_id"] as? String == "workspace-db")
            #expect(write.json["data_source_id"] as? String == "calls")
            #expect((write.json["sorts"] as? [[String: String]])?.first?["property"] == "Data")
        }
        let config = try #require(writes.first?.json["configuration"] as? [String: Any])
        let group = try #require(config["group_by"] as? [String: Any])
        #expect(group["property_id"] as? String == "p1")
        #expect(group["type"] as? String == "relation")
        let filter = try #require(writes.last?.json["filter"] as? [String: Any])
        #expect(filter["property"] as? String == "Progetto")
        #expect((filter["relation"] as? [String: Bool])?["is_empty"] == true)
    }

    @Test func callViewsRequireACompatibleProjectAndCompleteInventory() async throws {
        URLProtocol.registerClass(FakeNotion.self)
        defer { URLProtocol.unregisterClass(FakeNotion.self) }
        FakeNotion.calls = []
        FakeNotion.queued = [:]
        let client = NotionClient(token: "sample")
        for kind in ["number", "select"] {
            FakeNotion.answers = [
                "GET data_sources/calls": (200, ["parent": ["database_id": "db"], "properties": [
                    "Title": ["type": "title"], "Project": ["id": "p", "type": kind]
                ]]),
                "GET views": (200, ["results": [], "has_more": true])
            ]
            await #expect(throws: NotionError.self) { try await client.createCallViews(in: "calls") }
        }
        #expect(FakeNotion.calls.allSatisfy { $0.method == "GET" })
        #expect(FakeNotion.calls.filter { $0.path == "views" }.count == 1)
    }

    @Test func desktopReviewsNotionTitleAndProjectWithoutWritingToVault() async throws {
        URLProtocol.registerClass(FakeNotion.self)
        defer { URLProtocol.unregisterClass(FakeNotion.self) }
        let space = TestWorkspace()
        defer { space.remove() }
        let recording = try space.meeting()
        try Data(#"{"target":"note.md"}"#.utf8).write(to: recording.folder.appendingPathComponent("nota-bozza.json"))
        try Data("# Old".utf8).write(to: recording.folder.appendingPathComponent("nota-bozza.md"))
        var settings = Settings.defaults(in: space.folders())
        settings.notionDataSource = "calls"
        settings.notionDataSourceName = "Meetings"
        let routes = ReviewRoutes(settings: settings, historyURL: space.root.appendingPathComponent("history.json"),
                                  client: NotionClient(token: "sample"))
        FakeNotion.queued = [:]
        FakeNotion.calls = []
        FakeNotion.answers = [
            "GET data_sources/calls": (200, ["properties": [
                "Title": ["type": "title"], "Project": ["type": "select", "select": ["options": [["name": "Existing"]]]],
            ]]),
            "POST pages": (200, ["id": "test", "url": "https://www.notion.so/test"]),
        ]
        var choice = ReviewChoice()
        choice.markdown = "# Old"
        _ = try await routes.catalog(for: recording, choice: choice)
        #expect(FakeNotion.calls.isEmpty)
        choice.mode = .notion
        let catalog = try await routes.catalog(for: recording, choice: choice)
        #expect(catalog.canRegister && catalog.projects.first?.name == "Existing")
        choice.root = catalog.root
        choice.title = "Atlas / launch"
        #expect(catalog.databaseID == "calls")
        choice.path = "Existing"
        choice.databaseID = "other"
        let requests = FakeNotion.calls.count
        await #expect(throws: ProjectIssue.self) { try await routes.approve(in: recording, choice: choice) }
        #expect(FakeNotion.calls.count == requests)
        choice.databaseID = catalog.databaseID
        choice.path = "Unknown"
        await #expect(throws: ProjectIssue.self) { try await routes.approve(in: recording, choice: choice) }
        choice.project = ProjectFields(name: "Atlas", keywords: "Aurora")
        choice.path = try await routes.plan(choice)
        #expect(FakeNotion.calls.allSatisfy { $0.method == "GET" })
        let receipt = try await routes.approve(in: recording, choice: choice)
        #expect(receipt.location == "https://www.notion.so/test")
        let properties = try #require(FakeNotion.calls.last?.json["properties"] as? [String: Any])
        #expect((properties["Project"] as? [String: [String: String]])?["select"]?["name"] == "Atlas")
        let title = try #require(properties["Title"] as? [String: Any])
        #expect(String(describing: title).contains("Atlas / launch"))
        #expect(!FileManager.default.fileExists(atPath: settings.notesFolder.path))
    }

    @Test func newProjectUsesTheDatabaseSelectionAndRechecksTheSchema() async throws {
        URLProtocol.registerClass(FakeNotion.self)
        defer { URLProtocol.unregisterClass(FakeNotion.self) }
        let space = TestWorkspace()
        defer { space.remove() }
        let recording = try space.meeting()
        let note = CallNote(markdown: "# Demo", target: "Atlas/Demo.md", images: [])
        var local = ProjectMap.Project(name: "Other")
        local.vaultFolders = ["Atlas"]
        var remote = ProjectMap.Project(name: "Atlas")
        remote.client = "Acme"
        let map = ProjectMap(projects: [local, remote])
        let client = NotionClient(token: "sample")
        FakeNotion.queued = [:]
        for type in ["select", "multi_select", "rich_text"] {
            FakeNotion.calls = []
            FakeNotion.answers = [
                "GET data_sources/calls": (200, ["properties": [
                    "Title": ["type": "title"], "Project": ["type": type], "Client": ["type": "select"],
                ]]),
                "POST pages": (200, ["id": "test", "url": "https://www.notion.so/test"]),
            ]
            if type == "rich_text" {
                await #expect(throws: NotionError.self) {
                    try await saveCallNoteToNotion(note, recording: recording, client: client, dataSource: "calls",
                                                  map: map, registeringProject: true)
                }
                #expect(FakeNotion.calls.count == 1)
                continue
            }
            _ = try await saveCallNoteToNotion(note, recording: recording, client: client, dataSource: "calls",
                                               map: map, registeringProject: true)
            #expect(FakeNotion.calls.map(\.path) == ["data_sources/calls", "pages"])
            let properties = try #require(FakeNotion.calls.last?.json["properties"] as? [String: Any])
            #expect((properties["Client"] as? [String: [String: String]])?["select"]?["name"] == "Acme")
            if type == "select" {
                #expect((properties["Project"] as? [String: [String: String]])?[type]?["name"] == "Atlas")
            } else {
                #expect((properties["Project"] as? [String: [[String: String]]])?[type]?.first?["name"] == "Atlas")
            }
        }
    }

    @Test func aNoteBecomesAPageWithItsPictureInPlaceAndItsTranscriptInside() async throws {
        URLProtocol.registerClass(FakeNotion.self)
        defer { URLProtocol.unregisterClass(FakeNotion.self) }
        FakeNotion.calls = []
        FakeNotion.answers = [
            "GET data_sources/ds1": (200, ["properties": [
                "Nome": ["type": "title", "title": [:]],
                "Data": ["type": "date", "date": [:]],
                "Progetto": ["type": "select", "select": ["options": [["name": "Alfa"]]]],
            ]]),
            "POST file_uploads": (200, ["id": "up1", "status": "pending"]),
            "POST file_uploads/up1/send": (200, ["id": "up1", "status": "uploaded"]),
            "POST pages": (200, ["id": "page1", "url": "https://www.notion.so/Seconda-page1"]),
            "GET blocks/page1/children": (200, ["results": [
                ["id": "b0", "type": "heading_2", "heading_2": ["rich_text": [["plain_text": "Riassunto"]]]],
                ["id": "b1", "type": "paragraph", "paragraph": ["rich_text": [["plain_text": "NOTCHSCRIBE_IMMAGINE_1"]]]],
            ], "has_more": false]),
            "PATCH blocks/page1/children": (200, ["results": []]),
            "DELETE blocks/b1": (200, ["id": "b1"]),
        ]

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notion-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let recording = root.appendingPathComponent("2026-11-24 10-00-00")
        try FileManager.default.createDirectory(at: recording.appendingPathComponent("frames"), withIntermediateDirectories: true)
        try "# Call\n\n**Durata:** 12m  \n**Hanno parlato (1):** Giulia Bianchi  \n\n## Trascrizione\n\n**Giulia Bianchi** [00:01 → 00:05]\n: Ciao.\n"
            .write(to: recording.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
        try Data([0xFF, 0xD8, 0xFF]).write(to: recording.appendingPathComponent("frames/frame_001.jpg"))
        let note = CallNote(
            markdown: "---\ntags: [riunione]\n---\n\n# Seconda\n\n## Riassunto\n\n![[Alfa schema.jpg]]\n\nCome nella [[Prima]].\n",
            target: "Alfa/2026-11-24 - Seconda.md",
            images: [CallNote.Image(from: "frames/frame_001.jpg", to: "Alfa schema.jpg")])

        let saved = try await saveCallNoteToNotion(
            note, recording: MeetingPackage(folder: recording), client: NotionClient(token: "ntn_prova"), dataSource: "ds1",
            map: ProjectMap(projects: []))
        #expect(saved.url.absoluteString == "https://www.notion.so/Seconda-page1")
        #expect(saved.problems.isEmpty)

        let calls = FakeNotion.calls
        #expect(calls.map { "\($0.method) \($0.path)" } == [
            "GET data_sources/ds1", "POST file_uploads", "POST file_uploads/up1/send", "POST pages",
            "GET blocks/page1/children", "PATCH blocks/page1/children", "DELETE blocks/b1", "POST pages",
        ])
        #expect(calls.allSatisfy { $0.headers["Notion-Version"] == "2026-03-11" && $0.headers["Authorization"] == "Bearer ntn_prova" })
        let page = calls[3].json
        #expect((page["parent"] as? [String: String]) == ["type": "data_source_id", "data_source_id": "ds1"])
        #expect(page["markdown_version"] as? String == "v2")
        #expect(page["markdown"] as? String == "## Riassunto\n\nNOTCHSCRIBE_IMMAGINE_1\n\nCome nella Prima.\n")
        let properties = try #require(page["properties"] as? [String: Any])
        #expect(Set(properties.keys) == ["Nome", "Data", "Progetto"])
        #expect((properties["Progetto"] as? [String: [String: String]])?["select"]?["name"] == "Alfa")
        let image = calls[5].json
        #expect((image["position"] as? [String: Any])?["type"] as? String == "after_block")
        #expect(((image["position"] as? [String: Any])?["after_block"] as? [String: String])?["id"] == "b1")
        let block = (image["children"] as? [[String: Any]])?.first?["image"] as? [String: Any]
        #expect((block?["file_upload"] as? [String: String])?["id"] == "up1")
        // The picture keeps the name the assistant gave it, as its file name and its caption
        #expect(calls[1].json["filename"] as? String == "Alfa schema.jpg")
        #expect(((block?["caption"] as? [[String: Any]])?.first?["text"] as? [String: String])?["content"] == "Alfa schema")
        let transcript = calls[7].json
        #expect((transcript["parent"] as? [String: String]) == ["type": "page_id", "page_id": "page1"])
        #expect((transcript["markdown"] as? String)?.contains("**Giulia Bianchi** [00:01 → 00:05]\\\nCiao.") == true)
    }

    @Test func projectPeopleAndDecisionsAreLinkedPages() async throws {
        URLProtocol.registerClass(FakeNotion.self)
        defer { URLProtocol.unregisterClass(FakeNotion.self) }
        FakeNotion.calls = []
        FakeNotion.queued = [
            "POST pages": [
                (200, ["id": "prj1", "url": "https://www.notion.so/prj1"]),
                (200, ["id": "call1", "url": "https://www.notion.so/Call-call1"]),
                (200, ["id": "dec1", "url": "https://www.notion.so/dec1"]),
                (200, ["id": "tr1", "url": "https://www.notion.so/tr1"]),
            ],
        ]
        FakeNotion.answers = [
            "GET data_sources/call": (200, ["properties": [
                "Titolo": ["type": "title", "title": [:]],
                "Data": ["type": "date", "date": [:]],
                "Progetto": ["type": "relation", "relation": ["data_source_id": "prj"]],
                "Persone": ["type": "relation", "relation": ["data_source_id": "ppl"]],
                "Decisioni": ["type": "relation", "relation": ["data_source_id": "dec"]],
                "Cliente": ["type": "rollup", "rollup": [:]],
                "Registrazione": ["type": "rich_text", "rich_text": [:]],
            ]]),
            "GET data_sources/prj": (200, ["properties": [
                "Nome": ["type": "title", "title": [:]], "Cliente": ["type": "select", "select": ["options": []]],
                "Etichetta": ["type": "rich_text", "rich_text": [:]],
            ]]),
            "GET data_sources/ppl": (200, ["properties": [
                "Nome": ["type": "title", "title": [:]],
                "Progetti": ["type": "relation", "relation": ["data_source_id": "prj"]],
            ]]),
            "GET data_sources/dec": (200, ["properties": [
                "Decisione": ["type": "title", "title": [:]],
                "Stato": ["type": "select", "select": ["options": [["name": "Presa"]]]],
                "Call": ["type": "relation", "relation": ["data_source_id": "call"]],
                "Progetto": ["type": "relation", "relation": ["data_source_id": "prj"]],
                "Dettagli": ["type": "rich_text", "rich_text": [:]],
            ]]),
            "POST data_sources/prj/query": (200, ["results": []]),
            "POST data_sources/ppl/query": (200, ["results": [["id": "per1"]]]),
            "GET pages/per1": (200, ["properties": ["Progetti": ["type": "relation", "relation": [["id": "vecchio"]]]]]),
            "PATCH pages/per1": (200, ["id": "per1"]),
        ]

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notion-rel-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let recording = root.appendingPathComponent("2026-11-24 10-00-00")
        try FileManager.default.createDirectory(at: recording, withIntermediateDirectories: true)
        try "# Call\n\n**Durata:** 12m  \n**Hanno parlato (2):** Giulia Bianchi, Ferruccio Bellanti  \n\n## Trascrizione\n\n**Giulia Bianchi** [00:01 → 00:05]\n: Ciao.\n"
            .write(to: recording.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
        let note = CallNote(
            markdown: "# Seconda\n\n## Riassunto\n\nSi parte lunedì.\n",
            target: "Alfa/2026-11-24 - Seconda.md", images: [],
            decisions: [CallNote.Decision(title: "Partire lunedì", status: "presa", detail: "Tutti d'accordo")])

        let saved = try await saveCallNoteToNotion(
            note, recording: MeetingPackage(folder: recording), client: NotionClient(token: "ntn_prova"), dataSource: "call",
            map: ProjectMap(projects: []), recorder: "Ferruccio Bellanti", registeringProject: true)
        #expect(saved.problems.isEmpty)
        #expect(saved.url.absoluteString == "https://www.notion.so/Call-call1")
        // Made now: the project; Giulia was there already
        #expect(saved.created == ["prj1"])

        let calls = FakeNotion.calls
        #expect(calls.map { "\($0.method) \($0.path)" } == [
            "GET data_sources/call", "GET data_sources/prj", "POST data_sources/prj/query", "POST pages",
            "GET data_sources/ppl", "POST data_sources/ppl/query", "POST pages",
            "GET data_sources/ppl", "GET pages/per1", "PATCH pages/per1",
            "GET data_sources/dec", "POST pages", "POST pages",
        ])
        // The project made with its name; only Giulia looked for (who records is left out)
        #expect(((calls[3].json["properties"] as? [String: Any])?["Nome"] as? [String: Any]) != nil)
        #expect(calls.filter { $0.path == "data_sources/ppl/query" }.count == 1)
        let call = try #require(calls[6].json["properties"] as? [String: Any])
        #expect((call["Progetto"] as? [String: [[String: String]]])?["relation"] == [["id": "prj1"]])
        #expect((call["Persone"] as? [String: [[String: String]]])?["relation"] == [["id": "per1"]])
        #expect(call["Cliente"] == nil)
        #expect(((call["Registrazione"] as? [String: [[String: Any]]])?["rich_text"]?.first?["text"] as? [String: String])?["content"] == recording.path)
        // Giulia keeps her old project and gets this one
        #expect((calls[9].json["properties"] as? [String: [String: [[String: String]]]])?["Progetti"]?["relation"]
            == [["id": "vecchio"], ["id": "prj1"]])
        let decision = try #require(calls[11].json["properties"] as? [String: Any])
        #expect((decision["Call"] as? [String: [[String: String]]])?["relation"] == [["id": "call1"]])
        #expect((decision["Progetto"] as? [String: [[String: String]]])?["relation"] == [["id": "prj1"]])
        #expect((decision["Stato"] as? [String: [String: String]])?["select"]?["name"] == "Presa")
        #expect((calls[12].json["parent"] as? [String: String])?["page_id"] == "call1")
    }

    /// The guide's example: a person and a project already on Notion are not linked to each other (Finish takes
    /// away only what the example made)
    @Test func theExampleLeavesThePagesThatWereThereAsTheyWere() async throws {
        URLProtocol.registerClass(FakeNotion.self)
        defer { URLProtocol.unregisterClass(FakeNotion.self) }
        FakeNotion.calls = []
        FakeNotion.queued = [
            "POST pages": [
                (200, ["id": "call1", "url": "https://www.notion.so/Call-call1"]),
                (200, ["id": "tr1", "url": "https://www.notion.so/tr1"]),
            ],
        ]
        FakeNotion.answers = [
            "GET data_sources/call": (200, ["properties": [
                "Title": ["type": "title", "title": [:]],
                "Project": ["type": "relation", "relation": ["data_source_id": "prj"]],
                "People": ["type": "relation", "relation": ["data_source_id": "ppl"]],
            ]]),
            "GET data_sources/prj": (200, ["properties": ["Name": ["type": "title", "title": [:]]]]),
            "GET data_sources/ppl": (200, ["properties": [
                "Name": ["type": "title", "title": [:]],
                "Projects": ["type": "relation", "relation": ["data_source_id": "prj"]],
            ]]),
            "POST data_sources/prj/query": (200, ["results": [["id": "prj-old"]]]),
            "POST data_sources/ppl/query": (200, ["results": [["id": "per-old"]]]),
        ]

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notion-example-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let recording = root.appendingPathComponent("2026-11-24 10-00-00")
        try FileManager.default.createDirectory(at: recording, withIntermediateDirectories: true)
        try "# Call\n\n**Duration:** 12m  \n**Speakers (1):** Giulia Example  \n\n## Transcript\n\n**Giulia Example** [00:01 → 00:05]\n: Hello.\n"
            .write(to: recording.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
        let note = CallNote(markdown: "# Weekly sync\n\n## Summary\n\nMonday.\n", target: "Alfa/2026-11-24 - Weekly sync.md", images: [])

        let saved = try await saveCallNoteToNotion(
            note, recording: MeetingPackage(folder: recording), client: NotionClient(token: "ntn_prova"), dataSource: "call",
            map: ProjectMap(projects: []), linkFoundPeople: false)
        #expect(saved.problems.isEmpty)
        #expect(saved.created.isEmpty)
        // Neither the person's page nor the project's is read or changed
        #expect(!FakeNotion.calls.contains { $0.path.hasPrefix("pages/") })
    }

    @Test func theStructureIsBuiltLinked() async throws {
        URLProtocol.registerClass(FakeNotion.self)
        defer { URLProtocol.unregisterClass(FakeNotion.self) }
        FakeNotion.calls = []
        FakeNotion.queued = ["POST databases": ["prj", "ppl", "call", "dec"].map { (200, ["id": "db-\($0)", "data_sources": [["id": $0]]]) }]
        FakeNotion.answers = [
            "PATCH data_sources/prj": (200, [:]), "PATCH data_sources/ppl": (200, [:]),
            "PATCH data_sources/call": (200, [:]), "PATCH data_sources/dec": (200, [:]),
        ]
        let calls = try await NotionStructure.build(in: "pagina", client: NotionClient(token: "ntn_prova"))
        #expect(calls == "call")
        let sent = FakeNotion.calls
        #expect(sent.map { "\($0.method) \($0.path)" } == [
            "POST databases", "POST databases", "POST databases", "POST databases",
            "PATCH data_sources/prj", "PATCH data_sources/ppl", "PATCH data_sources/call", "PATCH data_sources/dec",
        ])
        #expect(sent.prefix(4).allSatisfy { ($0.json["parent"] as? [String: String])?["page_id"] == "pagina" })
        func properties(_ index: Int) -> [String: [String: Any]] {
            (sent[index].json["initial_data_source"] as? [String: Any])?["properties"] as? [String: [String: Any]] ?? [:]
        }
        func target(_ index: Int, _ name: String) -> String? {
            (properties(index)[name]?["relation"] as? [String: Any])?["data_source_id"] as? String
        }
        #expect(target(1, "Projects") == "prj")
        #expect(target(2, "Project") == "prj" && target(2, "People") == "ppl")
        #expect(target(3, "Call") == "call" && target(3, "Project") == "prj")
        #expect(((properties(2)["Project"]?["relation"] as? [String: Any])?["dual_property"] as? [String: String])?["synced_property_name"] == "Calls")
        let minutes = ((sent[4].json["properties"] as? [String: [String: Any]])?["Total minutes"]?["rollup"]) as? [String: String]
        #expect(minutes == ["function": "sum", "relation_property_name": "Calls", "rollup_property_name": "Minutes"])
        // The databases in English; a note finds its columns in them as in the Italian ones built before
        #expect(sent.prefix(4).map { (($0.json["title"] as? [[String: Any]])?.first?["text"] as? [String: String])?["content"] }
            == ["Projects", "People", "Calls", "Decisions"])
        // With the client's rollup added afterwards
        var columns = properties(2).filter { $0.key != "Title" }.mapValues { $0["type"] as? String ?? "" }
        columns["Client"] = (sent[6].json["properties"] as? [String: [String: Any]])?["Client"]?["type"] as? String
        let schema = NotionSchema(title: "Title", types: columns, relations: ["Project": "prj", "People": "ppl"])
        #expect(schema.related("progetto") == "prj" && schema.related("partecipanti") == "ppl" && schema.missing.isEmpty)
        #expect(NotionStructure.decisionOption("presa", among: ["Taken", "Postponed", "Open"]) == "Taken")
        #expect(NotionStructure.decisionOption("postponed", among: ["Presa", "Rimandata", "Aperta"]) == "Rimandata")
        #expect(NotionStructure.decisionOption("?", among: []) == "Open")
        #expect(NotionStructure.isCalls("Calls") && NotionStructure.isCalls("Call"))
    }

    @Test func whatNotionSaysNoIsToldInWords() async throws {
        URLProtocol.registerClass(FakeNotion.self)
        defer { URLProtocol.unregisterClass(FakeNotion.self) }
        FakeNotion.calls = []
        FakeNotion.answers = ["GET users/me": (401, ["object": "error", "code": "unauthorized", "message": "API token is invalid."])]
        await #expect(throws: NotionError(status: 401, code: "unauthorized", message: "API token is invalid.")) {
            try await NotionClient(token: "ntn_sbagliato").me()
        }
        #expect(NotionError(status: 404, code: "object_not_found", message: "").errorDescription?.contains("Connections") == true)
    }
}
