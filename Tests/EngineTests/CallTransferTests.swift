import EngineCore
import Foundation
import Testing

@Suite struct CallTransferTests {
    @Test func propertiesAsNotchscribeWritesThem() {
        let (properties, body) = parseProperties("""
            ---
            tags: [riunione, piano]
            date: 2026-10-29T13:36
            participants: [Ferruccio Bellanti, Piero Rossi]
            minutes: 52
            meeting: "[INT] ACME | Allineamento"
            persone:
              - Giulia
              - "Marco: lui"
            ---

            # Titolo
            """)
        #expect(properties.map(\.key) == ["tags", "date", "participants", "minutes", "meeting", "persone"])
        #expect(properties[0].value == .raw("[riunione, piano]"))
        #expect(properties[2].value == .raw("[Ferruccio Bellanti, Piero Rossi]"))
        #expect(TransferCall(id: "", title: "", folder: "", properties: properties, body: "").list("partecipanti")
            == ["Ferruccio Bellanti", "Piero Rossi"])
        #expect(properties[4].value == .text("[INT] ACME | Allineamento"))
        #expect(properties[5].value == .list(["Giulia", "Marco: lui"]))
        #expect(body == "\n# Titolo")
    }

    @Test func plainLinksBackToObsidian() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("indietro-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["Alfa/Call/Nota.md", "Alfa/00_Transcriptions/Nota (transcript).md", "allegati/Alfa/foto 1.jpg", "Altra.md"] {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "x".write(to: url, atomically: true, encoding: .utf8)
        }
        let text = """
            ---
            transcript: "../00_Transcriptions/Nota (transcript).md"
            ---

            Vedi [Altra](../../Altra.md), [la trascrizione](<../00_Transcriptions/Nota (transcript).md>) e il [sito](https://x.it).

            ![foto 1](<../../allegati/Alfa/foto 1.jpg>)

            [Manca](Manca.md) e `[codice](../../Altra.md)`.
            """
        #expect(obsidianMarkdown(text, at: "Alfa/Call/Nota.md", root: root) == """
            ---
            transcript: "[[Nota (transcript)]]"
            ---

            Vedi [[Altra]], [[Nota (transcript)|la trascrizione]] e il [sito](https://x.it).

            ![[foto 1.jpg]]

            [Manca](Manca.md) e `[codice](../../Altra.md)`.
            """)
    }

    /// A vault with one call (note, transcript, picture in a folder of its own) and the map.
    private func vault() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("trasferimento-\(UUID())")
        let files: [String: String] = [
            "00 - Mappa progetti e persone.md": "## Alfa\n- vault: Alfa\n",
            "Alfa/Call/2026-11-24 - Allineamento.md": """
                ---
                tags: [riunione]
                date: 2026-11-24T10:00
                minutes: 30
                participants: [Giulia Bianchi, Marco Verdi]
                transcript: "[[2026-11-24 - Allineamento (transcript)]]"
                status: approved
                ---

                # Allineamento

                Come nella [[Prima]].

                ![[Alfa/schema.jpg]]

                ## References

                - Transcript: [[2026-11-24 - Allineamento (transcript)]]
                """,
            "Alfa/00_Transcriptions/2026-11-24 - Allineamento (transcript).md": """
                ---
                tags: [transcript]
                note: "[[2026-11-24 - Allineamento]]"
                ---

                # 2026-11-24 - Allineamento (transcript)

                Automatic transcript of the call, made on the Mac by notchscribe. The note: [[2026-11-24 - Allineamento]]

                **Duration:** 30m  
                **Speakers (2):** Giulia Bianchi, Marco Verdi

                ## Transcript

                **Giulia Bianchi** [00:01 → 00:05]
                : Ciao.
                """,
            "Alfa/Call/Prima.md": "# Prima\n",
            "Altro/Appunti.md": "# Non è una call\n",
        ]
        for (path, text) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        let picture = root.appendingPathComponent("01 - Files/Images/Alfa/schema.jpg")
        try FileManager.default.createDirectory(at: picture.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([0xFF, 0xD8]).write(to: picture)
        return root
    }

    @Test func oneCallPickedByTitlePathOrNotionPage() {
        let call = TransferCall(id: "Alfa/Call/2026-11-24 - Allineamento.md", title: "2026-11-24 - Allineamento", folder: "Alfa/Call",
                                properties: [], body: "")
        #expect(callMatches(call, "allineamento") && callMatches(call, "Alfa/Call"))
        // Blank picks nothing (never everything)
        #expect(!callMatches(call, "") && !callMatches(call, "   "))
        #expect(!callMatches(call, "Budget"))
        let page = TransferCall(id: "a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d", title: "2026-11-25 - Stand-up Condor - Piano della settimana",
                                folder: "", properties: [], body: "")
        #expect(callMatches(page, "https://app.notion.com/p/2026-11-25-Stand-up-Condor-Piano-della-settimana-a1b2c3d4e5f64a7b8c9d0e1f2a3b4c5d"))
        #expect(callMatches(page, "https://app.notion.com/p/a1b2c3d4e5f64a7b8c9d0e1f2a3b4c5d?pvs=204"))
        #expect(callMatches(page, "a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d") && callMatches(page, "stand-up CONDOR"))
        // Another page's address: not this one, even if the title would say so
        #expect(!callMatches(page, "https://app.notion.com/p/2026-11-25-Stand-up-Condor-a1c2c3d4e5f600000000000000000002"))
    }

    @Test func aVaultsCallsAreRead() throws {
        let root = try vault()
        defer { try? FileManager.default.removeItem(at: root) }
        let map = try #require(ProjectMap.load(vault: root))
        let calls = readCalls(from: root, plain: false, map: map)
        #expect(calls.map(\.id) == ["Alfa/Call/2026-11-24 - Allineamento.md"])
        let call = try #require(calls.first)
        #expect(call.folder == "Alfa/Call")
        #expect(call.images.map(\.name) == ["schema.jpg"])
        #expect(call.body.contains("![[schema.jpg]]"))
        // Kept where they are: the transcript's link is written again with its new name
        #expect(call.property("stato") == .raw("approved"))
        #expect(call.text("progetto") == "Alfa")
        #expect(call.facts.time == "10:00" && call.facts.minutes == 30 && call.facts.people == ["Giulia Bianchi", "Marco Verdi"])
        #expect(call.transcript?.hasPrefix("# Transcript\n\n**Duration:** 30m") == true)
        #expect(call.transcript?.contains("La nota:") == false)
    }

    @Test func fromObsidianToAPlainFolderAndBack() throws {
        let root = try vault()
        defer { try? FileManager.default.removeItem(at: root) }
        let map = try #require(ProjectMap.load(vault: root))
        let call = try #require(readCalls(from: root, plain: false, map: map).first)

        let plain = root.appendingPathComponent("../cartella-\(UUID())").standardizedFileURL
        defer { try? FileManager.default.removeItem(at: plain) }
        // The same folders as the vault: its map says where the transcripts go
        let written = try writeCall(call, to: plain, plain: true, attachments: "allegati", inbox: "Inbox", map: map)
        #expect(written.path.hasSuffix("Alfa/Call/2026-11-24 - Allineamento.md"))
        let text = try String(contentsOf: written, encoding: .utf8)
        // Only the link to the note that stays behind (not a call) keeps Obsidian's form
        #expect(text.components(separatedBy: "[[").count == 2)
        // Between two folders the picture keeps its place
        #expect(text.contains("![schema](<../../01 - Files/Images/Alfa/schema.jpg>)"))
        #expect(text.contains("transcript: \"../00_Transcriptions/2026-11-24 - Allineamento (transcript).md\""))
        // A note that is not a call is not brought along: its link stays as written, to work again in Obsidian
        #expect(text.contains("Come nella [[Prima]]."))
        #expect(text.components(separatedBy: "- Transcript:").count == 2)
        let transcriptText = try String(
            contentsOf: plain.appendingPathComponent("Alfa/00_Transcriptions/2026-11-24 - Allineamento (transcript).md"), encoding: .utf8)
        #expect(transcriptText.contains("**Giulia Bianchi** [00:01 → 00:05]\n: Ciao."))
        #expect(transcriptText.contains("The note: [2026-11-24 - Allineamento](<../Call/2026-11-24 - Allineamento.md>)"))

        // And back: the plain folder read again gives the same call
        let again = try #require(readCalls(from: plain, plain: true, map: map).first)
        #expect(again.images.map(\.name) == ["schema.jpg"])
        #expect(again.body.contains("![[schema.jpg]]"))
        #expect(again.transcript == call.transcript)
        let back = root.appendingPathComponent("../vault-\(UUID())").standardizedFileURL
        defer { try? FileManager.default.removeItem(at: back) }
        let note = try writeCall(again, to: back, plain: false, attachments: "01 - Files/Images", inbox: "Inbox", map: map)
        let obsidian = try String(contentsOf: note, encoding: .utf8)
        #expect(obsidian.contains("transcript: \"[[2026-11-24 - Allineamento (transcript)]]\""))
        #expect(obsidian.contains("![[schema.jpg]]"))
        #expect(FileManager.default.fileExists(atPath: back.appendingPathComponent("01 - Files/Images/Alfa/schema.jpg").path))
    }

    @Test func aCallWithoutFolderGoesWhereItsMeetingsNotesAre() throws {
        let root = try vault()
        defer { try? FileManager.default.removeItem(at: root) }
        let map = try #require(ProjectMap.load(vault: root))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Alfa/Sprint/Call"), withIntermediateDirectories: true)
        var folders = FolderChoices()
        folders.record(meetings: ["Stand-up Alfa"], folder: "Alfa/Sprint/Call", date: "2026-11-20")
        // A folder that is not in this vault (a Notion project's name) is left out
        folders.record(meetings: ["Stand-up Alfa"], folder: "Alfa su Notion", date: "2026-11-25")
        let call = TransferCall(
            id: "pagina", title: "2026-11-25 - Stand-up", folder: "",
            properties: [("data", .raw("2026-11-25T09:42")), ("progetto", .text("Alfa")), ("riunione", .text("Stand-up Alfa"))],
            body: "# 2026-11-25 - Stand-up\n")
        let note = try writeCall(call, to: root, plain: false, attachments: "allegati", inbox: "Inbox", map: map, folders: folders)
        #expect(note.path.hasSuffix("Alfa/Sprint/Call/2026-11-25 - Stand-up.md"))
        // Without memory of the meeting: the project's folder
        let other = try writeCall(call, to: root, plain: false, attachments: "allegati", inbox: "Inbox", map: map)
        #expect(other.path.hasSuffix("Alfa/2026-11-25 - Stand-up.md"))
    }

    @Test func aTitleWithASlashNeverWritesOverAnotherNote() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("barra-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = root.appendingPathComponent("Inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try "# Plan\n\nGià qui.\n".write(to: inbox.appendingPathComponent("Plan.md"), atomically: true, encoding: .utf8)
        let map = ProjectMap(projects: [])
        let call = { (title: String) in
            TransferCall(id: title, title: title, folder: "", properties: [("date", .raw("2026-11-25T09:42"))], body: "# \(title)\n")
        }
        let slashed = try writeCall(call("Alfa/Plan"), to: root, plain: false, attachments: "allegati", inbox: "Inbox", map: map)
        #expect(slashed.lastPathComponent == "Alfa-Plan.md" && slashed.deletingLastPathComponent().lastPathComponent == "Inbox")
        let same = try writeCall(call("Plan"), to: root, plain: false, attachments: "allegati", inbox: "Inbox", map: map)
        #expect(same.lastPathComponent == "Plan (2).md")
        #expect(try String(contentsOf: inbox.appendingPathComponent("Plan.md"), encoding: .utf8) == "# Plan\n\nGià qui.\n")
        #expect(!FileManager.default.fileExists(atPath: inbox.appendingPathComponent("Alfa").path))
        #expect(noteFileName("../.hidden") == "-.hidden" && noteFileName("  ") == "Untitled")
    }

    @Test func theRegisterRemembersWhatWentWhere() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("registro-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        var register = TransferRegister()
        register.record("Alfa/Nota.md", at: "notion-1", route: "obsidian→notion")
        try register.save(to: file)
        let loaded = TransferRegister.load(from: file)
        #expect(loaded.destination(of: "Alfa/Nota.md", route: "obsidian→notion") == "notion-1")
        #expect(loaded.destination(of: "Alfa/Nota.md", route: "obsidian→cartella") == nil)
    }
}

@Suite struct NotionTransferTests {
    @Test func notionsTextBackToObsidian() {
        let page = """
            ## Partecipanti

            - <b>Giulia Bianchi</b>: product owner

            ## Riassunto

            <callout icon="📝" color="gray_bg">
            Si parte <i>lunedì</i>.

            Budget confermato.
            </callout>

            <image source="https://files.notion.so/abc/schema.png?x=1">Alfa schema</image>

            <toggle heading="h2">
            Momenti segnati ⭐

            - <b>\\[06:12\\]</b> la data non si tocca
            </toggle>

            <page url="https://www.notion.so/xyz">
            Nota (transcript)
            </page>
            """
        let converted = obsidianMarkdown(fromNotion: page, title: "Allineamento")
        #expect(converted.pictures.map(\.name) == ["Alfa schema.png"])
        #expect(converted.pictures.first?.source == "https://files.notion.so/abc/schema.png?x=1")
        #expect(converted.markdown == """
            # Allineamento

            ## Partecipanti

            - **Giulia Bianchi**: product owner

            ## Riassunto

            Si parte *lunedì*.

            Budget confermato.

            ![[Alfa schema.png]]

            ## Momenti segnati ⭐

            - **[06:12]** la data non si tocca

            """)
    }

    @Test func aTranscriptPageBackToTheEnginesWords() {
        let page = """
            Automatic transcript of the call, made on the Mac by notchscribe.

            <b>Durata:</b> 18m 40s<br /><b>Hanno parlato (2):</b> Giulia Bianchi, Marco Verdi

            ## Transcript

            <b>Giulia Bianchi</b> \\[00:05 → 00:40\\]<br />Buongiorno a tutti.

            <b>Marco Verdi</b> \\[00:41 → 01:30\\]<br />Sì, è pronto.
            """
        let words = transcriptFromNotion(obsidianMarkdown(fromNotion: page, title: "Nota (transcript)").markdown)
        // A transcript written in Italian before: its words come back as they were, its labels in English
        #expect(words == """
            # Transcript

            **Duration:** 18m 40s  
            **Speakers (2):** Giulia Bianchi, Marco Verdi

            ## Transcript

            **Giulia Bianchi** [00:05 → 00:40]
            : Buongiorno a tutti.

            **Marco Verdi** [00:41 → 01:30]
            : Sì, è pronto.

            """)
    }

    @Test func aPictureWithItsCaptionOnALineOfItsOwn() {
        // As Notion gives it back (2026-03-11): the caption between the tags, on its own line
        let page = """
            Il foglio.

            <image source="https://prod-files-secure.s3.us-west-2.amazonaws.com/a/b/budget.jpg?X-Amz-Date=1&X-Amz-Expires=3600#notion_record=block.1">
            2026-11-25 Condor piano
            </image>

            Dopo.
            """
        let converted = obsidianMarkdown(fromNotion: page, title: "Stand-up")
        #expect(converted.markdown == "# Stand-up\n\nIl foglio.\n\n![[2026-11-25 Condor piano.jpg]]\n\nDopo.\n")
        #expect(converted.pictures.map(\.name) == ["2026-11-25 Condor piano.jpg"])
        #expect(converted.pictures.first?.source.hasPrefix("https://prod-files-secure") == true)
    }

    @Test func aPictureWithoutCaptionIsNamedInTheNotesLanguage() {
        let page = "Il piano.\n\n![](https://example.org/a.jpg)\n"
        #expect(obsidianMarkdown(fromNotion: page, title: "Plan").pictures.map(\.name) == ["Plan image 1.jpg"])
        #expect(obsidianMarkdown(fromNotion: page, title: "Piano", language: .italian).pictures.map(\.name) == ["Piano immagine 1.jpg"])
    }

    @Test func notionsDatesInThisMacsTime() {
        let rome = TimeZone(identifier: "Europe/Rome")!
        #expect(noteDate(fromNotion: "2026-11-24T12:30:00.000Z", timeZone: rome) == "2026-11-24T13:30")
        #expect(noteDate(fromNotion: "2026-11-24T10:05:00+01:00", timeZone: rome) == "2026-11-24T10:05")
        #expect(noteDate(fromNotion: "2026-11-24", timeZone: rome) == "2026-11-24")
    }
}

/// With the pretend Notion: in its suite, which runs one test at a time
extension NotionClientTests {
    @Test func fromNotionToAFolderOnceOnly() async throws {
        URLProtocol.registerClass(FakeNotion.self)
        defer { URLProtocol.unregisterClass(FakeNotion.self) }
        FakeNotion.calls = []
        FakeNotion.queued = [:]
        let callPage: [String: Any] = ["id": "c1", "properties": [
            "Titolo": ["type": "title", "title": [["plain_text": "2026-11-24 - Allineamento"]]],
            "Data": ["type": "date", "date": ["start": "2026-11-24T09:00:00.000Z"]],
            "Minuti": ["type": "number", "number": 19],
            "Progetto": ["type": "relation", "relation": [["id": "p1"]]],
            "Persone": ["type": "relation", "relation": [["id": "g1"]]],
            "Tag": ["type": "multi_select", "multi_select": [["name": "riunione"]]],
        ]]
        FakeNotion.answers = [
            "GET data_sources/call": (200, ["properties": [
                "Titolo": ["type": "title", "title": [:]], "Data": ["type": "date", "date": [:]],
                "Minuti": ["type": "number", "number": [:]],
                "Progetto": ["type": "relation", "relation": ["data_source_id": "prj"]],
                "Persone": ["type": "relation", "relation": ["data_source_id": "ppl"]],
                "Tag": ["type": "multi_select", "multi_select": ["options": []]],
            ]]),
            "POST data_sources/call/query": (200, ["results": [callPage], "has_more": false]),
            "GET pages/c1": (200, callPage),
            "GET pages/p1": (200, ["properties": ["Nome": ["type": "title", "title": [["plain_text": "Alfa"]]]]]),
            "GET pages/g1": (200, ["properties": ["Nome": ["type": "title", "title": [["plain_text": "Giulia Bianchi"]]]]]),
            "GET blocks/c1/children": (200, ["results": [["id": "t1", "type": "child_page", "child_page": ["title": "2026-11-24 - Allineamento (transcript)"]]], "has_more": false]),
            "GET pages/c1/markdown": (200, ["markdown": "## Riassunto\n\n<callout icon=\"📝\">\nSi parte lunedì.\n</callout>\n\n<page url=\"https://x\">\nT\n</page>"]),
            "GET pages/t1/markdown": (200, ["markdown": "<b>Durata:</b> 19m<br /><b>Hanno parlato (1):</b> Giulia Bianchi\n\n## Transcript\n\n<b>Giulia Bianchi</b> \\[00:01 → 00:05\\]<br />Ciao."]),
        ]
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("danotion-\(UUID())")
        let register = root.appendingPathComponent("registro.json")
        defer { try? FileManager.default.removeItem(at: root) }
        let notes = root.appendingPathComponent("note")
        let map = ProjectMap(projects: [])
        let first = try await transferCalls(
            from: .notion("call"), to: .folder(notes, plain: false), client: NotionClient(token: "ntn_prova"), map: map,
            attachments: "allegati", inbox: "Inbox", recorder: "Ferruccio Bellanti", register: register) { _ in }
        #expect(first.total == 1 && first.done == 1 && first.failed.isEmpty)
        let note = try String(contentsOf: notes.appendingPathComponent("Inbox/2026-11-24 - Allineamento.md"), encoding: .utf8)
        // 09:00 UTC as this Mac's clock says it
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm"
        let local = clock.string(from: try #require(ISO8601DateFormatter().date(from: "2026-11-24T09:00:00Z")))
        #expect(note.hasPrefix("---\ntags: [meeting]\ndate: 2026-11-24T\(local)\nminutes: 19\nproject: Alfa\nparticipants:\n  - Giulia Bianchi\n"))
        #expect(note.contains("transcript: \"[[2026-11-24 - Allineamento (transcript)]]\""))
        #expect(note.contains("## Riassunto\n\nSi parte lunedì."))
        let transcript = try String(contentsOf: notes.appendingPathComponent("Inbox/00_Transcriptions/2026-11-24 - Allineamento (transcript).md"), encoding: .utf8)
        #expect(transcript.contains("**Giulia Bianchi** [00:01 → 00:05]\n: Ciao."))
        #expect(transcript.contains("**Duration:** 19m") && !transcript.contains("Durata") && !transcript.contains("Hanno parlato"))

        // A second run: nothing new, nothing copied twice
        let second = try await transferCalls(
            from: .notion("call"), to: .folder(notes, plain: false), client: NotionClient(token: "ntn_prova"), map: map,
            attachments: "allegati", inbox: "Inbox", recorder: "Ferruccio Bellanti", register: register) { _ in }
        #expect(second.total == 1 && second.skipped == 1 && second.done == 0)
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Inbox/2026-11-24 - Allineamento (2).md").path))
    }
}
