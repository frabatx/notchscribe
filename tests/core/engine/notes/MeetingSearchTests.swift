import EngineCore
import Foundation
import Testing

@Suite struct MeetingSearchTests {
    private func search(_ root: URL, _ query: String, destination: NoteDestination = .obsidian) throws -> [String: Any] {
        var settings = SharedSettings.load(from: root.appendingPathComponent("unused"))
        settings.destination = destination
        settings.notes = root
        let result = try MeetingSearch.response(Data(query.utf8), settings: settings)
        return try #require(JSONSerialization.jsonObject(with: result) as? [String: Any])
    }

    private func write(_ text: String, in root: URL, at path: String) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    @Test func existingCallListsAndOptOutArePreserved() throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let root = space.root.appendingPathComponent("Notes")
        let meeting = try space.meeting()
        let map = ProjectMap(projects: [])
        let note = CallNote(markdown: "# Demo", target: "Inbox/Demo.md", images: [])
        try write("books", in: root, at: "Books.base")
        try write("ignore", in: root, at: ".hidden/Meetings.base")
        _ = try note.save(from: meeting, in: root, map: map, createBase: false)
        #expect(try CallsBase.choices(in: root) == ["Books.base"])
        let existing = "Work/00 - Call.base"
        try write("custom filters", in: root, at: existing)
        #expect(try CallsBase.suggested(in: CallsBase.choices(in: root)) == existing)
        _ = try note.save(from: meeting, in: root, map: map)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Calls.base").path))
        #expect(try String(contentsOf: root.appendingPathComponent(existing), encoding: .utf8) == "custom filters")
        #expect(CallsBase.suggested(in: ["Calendars.base", "Area/Riunioni.base"]) == "Area/Riunioni.base")
        #expect(CallsBase.suggested(in: ["Recall.base", "Dashboard.base"]) == nil)
    }

    @Test func legacyCallsAndTimestampedQuotes() throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let root = space.root
        let note = """
        ---
        data: 2026-03-08T09:00
        progetto: Caffè
        partecipanti:
          - "Sam Lee"
          - Alex
        trascrizione: "[[Sync|testo]]"
        ---
        # Sessione
        Decisione: spedire lunedì.
        """
        try write(note.replacingOccurrences(of: "\n", with: "\r\n"), in: root, at: "Team/Notes/Call.md")
        let longTurn = String(repeating: "Prima ", count: 150) + "Confermo venerdì."
        try write("## Trascrizione\n\n**Sam** [01:12 → 01:15]\n: Dopo il collaudo.\n**Alex** [01:19]\n: \(longTurn)\n", in: root,
                  at: "Team/00_Transcriptions/Sync.md")
        try write("## Transcript\n\n**Alex** [01:00]\n: Unrelated.\n", in: root, at: "Other/00_Transcriptions/Sync.md")
        try write("---\ndate: 2026-03-09\nnotchscribe: meeting\n---\n# Quick check", in: root, at: "Inbox/Call.md")
        try write("---\nproject: Caffè\n---\ntranscript: unrelated", in: root, at: "Idea.md")
        try write(note, in: root, at: ".hidden/Draft.md")
        let all = try search(root, #"{"limit":1}"#)
        #expect(all["total"] as? Int == 2)
        let first = try #require((all["results"] as? [[String: Any]])?.first)
        #expect(first["note"] as? String == "Inbox/Call.md")
        let filtered = try search(root, #"{"from":"2026-03-08","through":"2026-03-08","person":"LEE","project":"caffe","query":"lunedi"}"#)
        let item = try #require((filtered["results"] as? [[String: Any]])?.first)
        #expect(item["excerpt"] as? String == "Decisione: spedire lunedì.")
        #expect(try search(root, #"{"unassigned":true}"#)["total"] as? Int == 1)
        #expect(try search(root, #"{"query":"collaudo"}"#)["total"] as? Int == 0)
        let spoken = try search(root, #"{"query":"collaudo","transcripts":true}"#)
        let result = try #require((spoken["results"] as? [[String: Any]])?.first)
        #expect(result["transcript"] as? String == "Team/00_Transcriptions/Sync.md")
        let quote = try #require((result["quotes"] as? [[String: Any]])?.first)
        #expect(quote["time"] as? Double == 72)
        #expect(quote["speaker"] as? String == "Sam")
        #expect(quote["text"] as? String == "Dopo il collaudo.")
        let late = try search(root, #"{"query":"venerdi","transcripts":true}"#)
        let second = try #require((late["results"] as? [[String: Any]])?.first)
        let snippet = try #require((second["quotes"] as? [[String: Any]])?.first?["text"] as? String)
        #expect(snippet.hasPrefix("…") && snippet.hasSuffix("Confermo venerdì."))
        #expect(try search(root, #"{"query":"unrelated","transcripts":true}"#)["total"] as? Int == 0)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Calls.base").path))
    }

    @Test func searchActualSavedNotesInBothFormats() throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let meeting = try space.meeting()
        try write("## Transcript\n\n**You** [00:30 → 00:31]\n: Indigo.\n", in: meeting.folder, at: "transcript.md")
        for plain in [true, false] {
            let root = space.root.appendingPathComponent(plain ? "Markdown" : "Obsidian")
            let note = CallNote(markdown: "# Demo", target: "Inbox/Quick check.md", images: [])
            _ = try note.save(from: meeting, in: root, map: ProjectMap(projects: []), plain: plain)
            let result = try search(root, #"{"query":"indigo","transcripts":true}"#, destination: plain ? .folder : .obsidian)
            #expect(result["total"] as? Int == 1)
            #expect(result["missingTranscripts"] as? Int == 0)
            #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Calls.base").path) == !plain)
        }
    }

    @Test func notesWithoutSpeechStaySearchableAndTransferable() throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let meeting = try space.meeting()
        let map = ProjectMap(projects: [])
        for plain in [true, false] {
            let root = space.root.appendingPathComponent(plain ? "Markdown" : "Obsidian")
            let note = CallNote(markdown: "# Demo", target: "Inbox/Call.md", images: [])
            _ = try note.save(from: meeting, in: root, map: map, plain: plain)
            try write("---\nnotchscribe: other\n---\n# Idea", in: root, at: "unrelated.md")
            #expect(try search(root, #"{"unassigned":true}"#)["total"] as? Int == 1)
            #expect(readCalls(from: root, plain: plain, map: map).map(\.title) == ["Call"])
        }
    }

    @Test func refuseInvalidRequestsAndExternalOrAmbiguousLinks() throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let root = space.root.appendingPathComponent("Vault")
        let words = "## Transcript\n\n**Guest** [00:30]\n: Outside.\n"
        try write(words, in: space.root, at: "00_Transcriptions/Outside.md")
        for prefix in ["A", "B"] { try write(words, in: root, at: prefix + "/00_Transcriptions/Shared.md") }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("A/00_Transcriptions/Link.md"),
                                                  withDestinationURL: space.root.appendingPathComponent("00_Transcriptions/Outside.md"))
        for (index, link) in ["[[Shared]]", "../00_Transcriptions/Outside.md", "[[Link]]", "https://example.org"].enumerated() {
            try write("---\ntranscript: \"\(link)\"\n---\n# Call", in: root, at: "\(index).md")
        }
        let page = try search(root, #"{"query":"outside","transcripts":true}"#)
        #expect(page["total"] as? Int == 0)
        #expect(page["missingTranscripts"] as? Int == 4)
        #expect(throws: (any Error).self) { try search(root, "{}", destination: .notion) }
        for request in [#"{"from":"2026-02-29"}"#, #"{"project":"A","unassigned":true}"#, #"{"limit":51}"#,
                        #"{"offset":-1}"#, #"{"transcripts":true}"#, #"{"root":"/"}"#] {
            #expect(throws: (any Error).self) { try search(root, request) }
        }
    }
}
