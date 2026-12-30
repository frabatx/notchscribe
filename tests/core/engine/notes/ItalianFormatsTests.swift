import EngineCore
import Foundation
import Testing

/// Until December 2026 everything was written in Italian: transcripts, the calls' properties, the board's columns,
/// the project map. Those files are still read as they are.
@Suite struct ItalianFormatsTests {
    let transcript = """
        # Call

        **Data:** 2026-11-09
        **Durata:** 18m 51s
        **Hanno parlato (1):** Giulia Bianchi

        ## Speaker Mapping

        | Voce | Nome | Come |
        |---|---|---|
        | S1 (10.0 min) | Giulia Bianchi | segnato a schermo come "sta parlando" |
        | S2 (8.0 min) | Voce 2 | non riconosciuta |

        > Voci senza nome: Voce 2. Persone viste a schermo: Giulia Bianchi. Chi registra non ha un riquadro con nome.

        ## Momenti segnati ⭐

        - **[01:00]** la data

        ## Trascrizione

        **Giulia Bianchi** [00:01 → 00:05]
        : Ciao.

        **Voce 2** [00:06 → 00:09]
        : Buongiorno.
        """

    @Test func anItalianTranscriptIsStillRead() {
        #expect(callSpeakers(transcript) == ["Giulia Bianchi"])
        #expect(callMinutes(transcript) == 19)
        #expect(!isPersonName("Voce 2") && !isPersonName("Voice 3"))
        #expect(LiveCall.transcriptLines(transcript).map(\.speaker) == ["Giulia Bianchi", "Voce 2"])
        let vault = vaultTranscript(transcript, note: "N", facts: CallFacts(date: "2026-11-09"), language: .italian)
        // The copy in the notes folder has the English headings and labels, as the formats are for everyone
        #expect(vault.contains("# N (trascrizione)") && vault.contains("## Marked moments ⭐\n\n- **[01:00]** la data"))
        #expect(vault.contains("## Transcript\n\n**Giulia Bianchi**") && vault.contains("**Duration:** 18m 51s"))
        #expect(vault.contains("**Speakers (1):** Giulia Bianchi") && !vault.contains("Durata") && !vault.contains("## Trascrizione"))
        let notion = notionTranscriptText(transcript, language: .italian)
        let windows = transcript.replacingOccurrences(of: "\n", with: "\r\n")
        #expect(vaultTranscript(windows, note: "N", facts: CallFacts(date: "2026-11-09"), language: .italian) == vault)
        #expect(notionTranscriptText(windows, language: .italian) == notion)
        #expect(!vault.contains("sul Mac") && !notion.contains("sul Mac"))
        #expect(notion.contains("**Duration:** 18m 51s") && notion.contains("## Marked moments ⭐") && notion.contains("## Transcript"))
        #expect(!notion.contains("Hanno parlato") && !notion.contains("## Momenti segnati"))
        let named = namingVoice(transcript, label: "S2", from: "Voce 2", to: "Marco Verdi")
        #expect(named.contains("**Hanno parlato (2):** Giulia Bianchi, Marco Verdi") && !named.contains("> Voci senza nome"))
    }

    @Test func anItalianLabelIsWrittenAgainInEnglish() {
        #expect(TranscriptFormat.englishLine("**Durata:** 18m 51s") == "**Duration:** 18m 51s")
        #expect(TranscriptFormat.englishLine("**Hanno parlato (2):** A, B") == "**Speakers (2):** A, B")
        #expect(TranscriptFormat.englishLine("## Frames") == "## Frames")
        #expect(TranscriptFormat.englishLine("## Frame") == "## Frames")
        #expect(TranscriptFormat.englishLine("Durata della call") == "Durata della call")
    }

    @Test func italianPropertiesAreReadAndWrittenAgainInEnglish() {
        let note = "---\ndata: 2026-11-09T10:00\nprogetto: Alfa\nstato: approvata\ntags: [riunione]\n---\n# N\n"
        let updated = settingProperties(note, callProperties(CallFacts(date: "2026-11-09", time: "11:00", project: "Alfa")))
        #expect(updated.hasPrefix("---\ndate: 2026-11-09T11:00\nproject: Alfa\nstato: approvata\ntags: [riunione]\n---"))
        let call = TransferCall(id: "", title: "", folder: "", properties: parseProperties(note).properties, body: "")
        #expect(call.text("project") == "Alfa" && call.text("progetto") == "Alfa" && call.facts.time == "10:00")
        let english = CallKey.englishProperties(parseProperties(note).properties)
        #expect(english.map(\.key) == ["date", "project", "status", "tags"])
        #expect(english[2].value == .text("approved") && english[3].value == .raw("[meeting]"))
    }

    @Test func theEnginesItalianOptionsButNotTheirValues() {
        // A task titled "--nota" keeps its title; the "--nota" after it is an option
        #expect(englishArguments(["compiti", "--aggiungi", "--nota", "--nota", "x.md"]) == ["tasks", "--add", "--nota", "--note", "x.md"])
        #expect(englishArguments(["converti", "--da", "cartella", "--a", "notion", "--prova"])
            == ["convert", "--from", "cartella", "--to", "notion", "--dry-run"])
        #expect(englishArguments(["voci", "--correggi", "Elio", "Rossi", "--in", "Elio Verdi"])
            == ["voices", "--rename", "Elio", "Rossi", "--to", "Elio Verdi"])
        #expect(englishArguments(["tasks", "--done", "TASK-3", "--motivo", "--a"]) == ["tasks", "--done", "TASK-3", "--reason", "--a"])
        // A command's name is a command only in first place
        #expect(englishArguments(["tasks", "--add", "nota"]) == ["tasks", "--add", "nota"])
        #expect(englishArguments(["registrazione.mov", "--voci", "--me", "--a"]) == ["registrazione.mov", "--voices", "--me", "--a"])
    }

    @Test func onlyNotchscribesItalianTagsBecomeEnglish() {
        // Quoted items too, with their quotes; a tag the user made ("approvata") stays: it is not a status
        let inline = CallKey.englishProperties(parseProperties("---\ntags: [\"riunione\", 'approvata', budget]\n---\n").properties)
        #expect(inline[0].value == .raw("[\"meeting\", 'approvata', budget]"))
        let block = CallKey.englishProperties(parseProperties("---\ntags:\n  - \"trascrizione\"\n  - approvata\n---\n").properties)
        #expect(block[0].value == .list(["transcript", "approvata"]))
        #expect(CallKey.englishProperties([("tags", .text("riunione"))])[0].value == .text("meeting"))
        #expect(CallKey.englishTag("approvata") == "approvata" && CallKey.englishTag("riunione") == "meeting")
        #expect(CallKey.englishProperties([("stato", .raw("approvata"))])[0].value == .text("approved"))
    }

    @Test func anItalianMapAndBoardAreStillRead() throws {
        let map = ProjectMap.parse("## Alfa\n- cliente: Contoso\n- etichetta: alfa\n- persone: Giulia Bianchi (da confermare)\n- riunioni Teams: Sync\n")
        #expect(map.projects.first?.client == "Contoso" && map.projects.first?.tag == "alfa")
        #expect(map.projects.first?.people == ["Giulia Bianchi"] && map.projects.first?.meetings == ["Sync"])
        #expect(BoardTask(title: "x", status: "Aspetto da altri").status == "Waiting")
        #expect(BoardTask(title: "x", status: "Fatto").isDone)
        let board = TaskBoard(folder: FileManager.default.temporaryDirectory.appendingPathComponent("bacheca-italiana-\(UUID())"))
        defer { try? FileManager.default.removeItem(at: board.folder) }
        try FileManager.default.createDirectory(at: board.tasksFolder, withIntermediateDirectories: true)
        try "---\nid: TASK-1\ntitle: 'Prova'\nstatus: 'In corso'\n---\n".write(
            to: board.tasksFolder.appendingPathComponent("task-1 - Prova.md"), atomically: true, encoding: .utf8)
        #expect(board.load().first?.status == "In Progress")
    }

    @Test func theReferencesStayInTheNotesLanguage() {
        #expect(linkingTranscript("# N\n", transcript: "N (trascrizione)", language: .italian)
            == "# N\n\n## Riferimenti\n\n- Trascrizione: [[N (trascrizione)]]\n")
        #expect(linkingTranscript("# N\n\n## Riferimenti\n", transcript: "N (transcript)")
            == "# N\n\n## Riferimenti\n- Transcript: [[N (transcript)]]\n")
        #expect(linkingTranscript("# N\n", transcript: "N (transcript)") == "# N\n\n## References\n\n- Transcript: [[N (transcript)]]\n")
    }

    @Test func theNotesLanguageOfASettingsFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lingua-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("settings.json")
        #expect(NoteLanguage.load(from: file) == .english)  // a new installation
        try #"{"recorderName": "Sara"}"#.write(to: file, atomically: true, encoding: .utf8)
        #expect(NoteLanguage.load(from: file) == .italian)  // written before the choice existed
        try #"{"recorderName": "Sara", "noteLanguage": "en"}"#.write(to: file, atomically: true, encoding: .utf8)
        #expect(NoteLanguage.load(from: file) == .english)
    }
}
