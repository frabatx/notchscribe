import EngineCore
import Foundation
import Testing

@Suite struct PlainMarkdownTests {
    private let names: [String: String] = [
        "nota": "Progetto/Call/Nota.md",
        "nota (transcript)": "Progetto/00_Transcriptions/Nota (transcript).md",
        "schema.jpg": "allegati/Progetto/schema.jpg",
        "altra": "Altra.md",
        "altra.md": "Altra.md",
    ]

    private func plain(_ text: String, at file: String = "Progetto/Call/Nota.md") -> String {
        plainMarkdown(text, at: file) { names[$0.lowercased()] }
    }

    @Test func linksAndPicturesBecomeRelative() {
        #expect(plain("Vedi [[Nota (transcript)]] e [[Altra]].")
            == "Vedi [Nota (transcript)](<../00_Transcriptions/Nota (transcript).md>) e [Altra](../../Altra.md).")
        #expect(plain("![[schema.jpg]]") == "![schema](../../allegati/Progetto/schema.jpg)")
        #expect(plain("![[schema.jpg|400]]") == "![schema](../../allegati/Progetto/schema.jpg)")
        #expect(plain("![[schema.jpg|L'architettura]]") == "![L'architettura](../../allegati/Progetto/schema.jpg)")
        #expect(plain("[[Altra|l'altra nota]]") == "[l'altra nota](../../Altra.md)")
        #expect(plain("[[Altra#Punti aperti (2)]]") == "[Altra › Punti aperti (2)](../../Altra.md#punti-aperti-2)")
        #expect(plain("[[Altra.md]]") == "[Altra](../../Altra.md)")
        // From the notes folder itself
        #expect(plain("[[Nota]]", at: "Indice.md") == "[Nota](Progetto/Call/Nota.md)")
    }

    @Test func unknownLinksBecomeText() {
        #expect(plain("Con [[Elio Rossi]] e [[Chi|Giulia]].") == "Con Elio Rossi e Giulia.")
        #expect(plain("![[manca.png]]") == "![manca](manca.png)")
    }

    @Test func propertiesGetThePathAndCodeStaysAsItIs() {
        let note = """
            ---
            tags: [riunione]
            transcript: "[[Nota (transcript)]]"
            ---

            Il comando `[[Altra]]` e:
            ```
            [[Altra]]
            ```
            ma [[Altra]] sì.
            """
        #expect(plain(note) == """
            ---
            tags: [riunione]
            transcript: "../00_Transcriptions/Nota (transcript).md"
            ---

            Il comando `[[Altra]]` e:
            ```
            [[Altra]]
            ```
            ma [Altra](../../Altra.md) sì.
            """)
    }

    @Test func relativePaths() {
        #expect(relativeLink(from: "A/B", to: "A/B/x.md") == "x.md")
        #expect(relativeLink(from: "A/B", to: "A/C/x.md") == "../C/x.md")
        #expect(relativeLink(from: "", to: "A/x.md") == "A/x.md")
        #expect(relativeLink(from: "A", to: "x.md") == "../x.md")
        // A folder named like the file
        #expect(relativeLink(from: "A/x.md", to: "A/x.md") == "../x.md")
        #expect(linkDestination("a b.md") == "<a b.md>")
        #expect(linkDestination("ab.md") == "ab.md")
    }

    @Test func namesFoundOnDiskTheShortestPathFirstAndTheNewFilesWin() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nomi-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["A/B/Nota.md", "A/Nota.md", "img/foto.jpg", ".nascosta/Segreta.md", "A/dati.json"] {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "x".write(to: url, atomically: true, encoding: .utf8)
        }
        var names = NoteNames(scanning: root)
        #expect(names.resolve("Nota") == "A/Nota.md")
        #expect(names.resolve("nota.md") == "A/Nota.md")
        #expect(names.resolve("A/B/Nota") == "A/B/Nota.md")
        #expect(names.resolve("foto.jpg") == "img/foto.jpg")
        #expect(names.resolve("Segreta") == nil)
        #expect(names.resolve("dati.json") == nil)
        names.add("C/D/Nota.md")
        #expect(names.resolve("Nota") == "C/D/Nota.md")
    }

    @Test func aNoteWrittenByHandInAPlainFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("semplice-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let notes = root.appendingPathComponent("note")
        let recording = root.appendingPathComponent("Movies/2026-11-09 14-05-00")
        let calls = notes.appendingPathComponent("Alfa/Call")
        for folder in [calls, recording] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try "## Alfa\n- vault: Alfa\n".write(to: notes.appendingPathComponent(ProjectMap.noteName), atomically: true, encoding: .utf8)
        try "# Call\n\n**Duration:** 30m 10s  \n**Speakers (1):** Lucio Cavallin  \n\n## Transcript\n\n**Lucio Cavallin** [00:01 → 00:05]\n: Ciao.\n"
            .write(to: recording.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
        let note = calls.appendingPathComponent("2026-11-09 - Call.md")
        try "# Call\n\nTesto.\n".write(to: note, atomically: true, encoding: .utf8)
        let map = try #require(ProjectMap.load(vault: notes))

        let filed = try filingTranscript(recording: recording, note: note, vault: notes, map: map, plain: true)
        let text = try String(contentsOf: note, encoding: .utf8)
        #expect(text.contains("transcript: \"../00_Transcriptions/2026-11-09 - Call (transcript).md\""))
        #expect(text.contains("- Transcript: [2026-11-09 - Call (transcript)](<../00_Transcriptions/2026-11-09 - Call (transcript).md>)"))
        #expect(!text.contains("[["))
        let transcript = try String(contentsOf: filed.transcript, encoding: .utf8)
        #expect(transcript.contains("The note: [2026-11-09 - Call](<../Call/2026-11-09 - Call.md>)"))
        #expect(transcript.contains("note: \"../Call/2026-11-09 - Call.md\""))
        // Once more: the link is not added twice
        _ = try filingTranscript(recording: recording, note: note, vault: notes, map: map, plain: true)
        #expect(try String(contentsOf: note, encoding: .utf8) == text)
    }
}

@Suite struct CallNoteTests {
    /// A recording with its transcript and a screenshot, a notes folder with the map and an older note.
    private func setUp() throws -> (root: URL, recording: MeetingPackage, notes: URL, map: ProjectMap) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("salva-\(UUID())")
        let notes = root.appendingPathComponent("note")
        let recording = root.appendingPathComponent("Movies/2026-11-24 10-00-00")
        for folder in [notes.appendingPathComponent("Alfa/Call"), recording.appendingPathComponent("frames")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try "## Alfa\n- vault: Alfa\n".write(to: notes.appendingPathComponent(ProjectMap.noteName), atomically: true, encoding: .utf8)
        try "# Prima\n".write(to: notes.appendingPathComponent("Alfa/Call/2026-11-10 - Prima.md"), atomically: true, encoding: .utf8)
        try "# Call\n\n**Duration:** 12m  \n**Speakers (1):** Giulia Bianchi  \n\n## Transcript\n\n**Giulia Bianchi** [00:01 → 00:05]\n: Ciao.\n"
            .write(to: recording.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
        try Data([0xFF, 0xD8]).write(to: recording.appendingPathComponent("frames/frame_001.jpg"))
        return (root, MeetingPackage(folder: recording), notes, try #require(ProjectMap.load(vault: notes)))
    }

    private let note = CallNote(
        markdown: "---\ntags: [riunione]\n---\n\n# Seconda\n\nCome nella [[2026-11-10 - Prima]].\n\n![[Alfa schema.jpg]]\n",
        target: "Alfa/Call/2026-11-24 - Seconda.md",
        images: [CallNote.Image(from: "frames/frame_001.jpg", to: "allegati/Alfa/Alfa schema.jpg")])

    @Test func inObsidianAsAlways() throws {
        let (root, recording, notes, map) = try setUp()
        defer { try? FileManager.default.removeItem(at: root) }
        let saved = try note.save(from: recording, in: notes, map: map)
        let base = notes.appendingPathComponent("Calls.base")
        let yaml = try String(contentsOf: base, encoding: .utf8)
        for field in ["All calls", "By project", "No project", "note.trascrizione", "note.transcript", "00_Transcriptions"] {
            #expect(yaml.contains(field))
        }
        try "My own view".write(to: base, atomically: true, encoding: .utf8)
        #expect(try CallsBase.create(in: notes) == false)
        _ = try note.save(from: recording, in: notes, map: map)
        #expect(try String(contentsOf: base, encoding: .utf8) == "My own view")
        let text = try String(contentsOf: saved.note, encoding: .utf8)
        #expect(text.contains("Come nella [[2026-11-10 - Prima]]."))
        #expect(text.contains("![[Alfa schema.jpg]]"))
        #expect(text.contains("- Transcript: [[2026-11-24 - Seconda (transcript)]]"))
        #expect(text.contains("transcript: \"[[2026-11-24 - Seconda (transcript)]]\"\nstatus: approved\n"))
        #expect(saved.transcript?.path.hasSuffix("note/Alfa/00_Transcriptions/2026-11-24 - Seconda (transcript).md") == true)
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("allegati/Alfa/Alfa schema.jpg").path))
    }

    @Test func inAPlainFolderEveryLinkIsRelative() throws {
        let (root, recording, notes, map) = try setUp()
        defer { try? FileManager.default.removeItem(at: root) }
        let saved = try note.save(from: recording, in: notes, map: map, plain: true)
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Calls.base").path))
        let text = try String(contentsOf: saved.note, encoding: .utf8)
        #expect(!text.contains("[["))
        #expect(text.contains("Come nella [2026-11-10 - Prima](<2026-11-10 - Prima.md>)."))
        #expect(text.contains("![Alfa schema](<../../allegati/Alfa/Alfa schema.jpg>)"))
        #expect(text.contains("- Transcript: [2026-11-24 - Seconda (transcript)](<../00_Transcriptions/2026-11-24 - Seconda (transcript).md>)"))
        #expect(text.contains("transcript: \"../00_Transcriptions/2026-11-24 - Seconda (transcript).md\""))
        let transcript = try String(contentsOf: try #require(saved.transcript), encoding: .utf8)
        #expect(transcript.contains("The note: [2026-11-24 - Seconda](<../Call/2026-11-24 - Seconda.md>)"))
        #expect(!transcript.contains("[["))
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("allegati/Alfa/Alfa schema.jpg").path))
        // A second save of the same name gets its own files, with the links to them
        let again = try note.save(from: recording, in: notes, map: map, plain: true)
        #expect(again.note.lastPathComponent == "2026-11-24 - Seconda (2).md")
        #expect(try String(contentsOf: again.note, encoding: .utf8).contains("(<../00_Transcriptions/2026-11-24 - Seconda (2) (transcript).md>)"))
    }
}
