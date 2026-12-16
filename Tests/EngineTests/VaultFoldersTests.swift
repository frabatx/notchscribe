import EngineCore
import Foundation
import Testing

@Suite struct VaultFoldersTests {
    private func map() -> ProjectMap {
        var nova = ProjectMap.Project(name: "NOVA")
        nova.vaultFolders = ["04 - Work/03 - NOVA"]
        return ProjectMap(projects: [nova])
    }

    @Test func treeOfAProjectWithoutArchivesAndTranscripts() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vault-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        for folder in ["P/05 - Call/Lucio", "P/05 - Call/Brixo", "P/03 - Prodotto", "P/_Archivio/vecchio", "P/00_Transcriptions", "P/.nascosta"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        #expect(folderTree(in: root, under: "P") == ["P", "P/03 - Prodotto", "P/05 - Call", "P/05 - Call/Brixo", "P/05 - Call/Lucio"])
        #expect(folderTree(in: root, under: "P", depth: 1) == ["P", "P/03 - Prodotto", "P/05 - Call"])
    }

    @Test func transcriptsGoInTheProjectFolder() {
        #expect(transcriptionsFolder(forNote: "04 - Work/03 - NOVA/05 - Call/Lucio/2026-11-08 - Call.md", map: map())
            == "04 - Work/03 - NOVA/00_Transcriptions")
        // Outside the map's projects: beside the note
        #expect(transcriptionsFolder(forNote: "04 - Work/_Inbox riunioni/2026-11-08 - Call.md", map: map())
            == "04 - Work/_Inbox riunioni/00_Transcriptions")
    }

    @Test func pathsStayInsideTheVault() {
        #expect(cleanVaultPath("  `/04 - Work/../03 - NOVA//Refining/` ") == "04 - Work/03 - NOVA/Refining")
        #expect(cleanVaultPath("«02 - Piattaforma/Epiche»") == "02 - Piattaforma/Epiche")
    }

    @Test func transcriptForTheVaultKeepsTheWordsAndDropsTheTechnicalParts() {
        let engine = """
            # Call 2026-11-08

            **Date:** 2026-11-08
            **Duration:** 1h 2m 3s
            **Speakers (2):** Ferruccio Bellanti, Lucio Cavallin
            **Generato da:** notchscribe-engine

            > ⚠️ Nel microfono parla anche M3

            ## Speaker Mapping

            | Voce | Nome |

            ## Marked moments ⭐

            - **[37:33]** budget

            ## Frame

            - frame_001.jpg

            ## Transcript

            **Lucio Cavallin** [00:01 → 00:05]
            : Ciao Ferruccio.
            """
        let facts = CallFacts(
            date: "2026-11-08", time: "13:49", minutes: 62, project: "NOVA", client: "NOVA",
            people: ["Ferruccio Bellanti", "Lucio Cavallin"], meeting: "[EXT] NOVA | Allineamento")
        let text = vaultTranscript(engine, note: "2026-11-08 - Call Lucio", facts: facts)
        #expect(text.hasPrefix("""
            ---
            tags: [transcript]
            date: 2026-11-08T13:49
            minutes: 62
            project: NOVA
            client: NOVA
            participants:
              - Ferruccio Bellanti
              - Lucio Cavallin
            meeting: "[EXT] NOVA | Allineamento"
            note: "[[2026-11-08 - Call Lucio]]"
            ---

            # 2026-11-08 - Call Lucio (transcript)
            """))
        #expect(text.contains("**Duration:** 1h 2m 3s"))
        #expect(text.contains("## Marked moments ⭐\n\n- **[37:33]** budget"))
        #expect(text.contains("## Transcript\n\n**Lucio Cavallin** [00:01 → 00:05]\n: Ciao Ferruccio."))
        #expect(!text.contains("Speaker Mapping") && !text.contains("frame_001") && !text.contains("⚠️") && !text.contains("Generato da"))
    }

    @Test func noteLinksItsTranscript() {
        #expect(linkingTranscript("# Nota\n\n## References\n- Transcript: /x\n", transcript: "N (transcript)")
            == "# Nota\n\n## References\n- Transcript: [[N (transcript)]]\n- Transcript: /x\n")
        #expect(linkingTranscript("# Nota\n\n## References\n\n- Transcript: /x\n", transcript: "N (transcript)")
            == "# Nota\n\n## References\n\n- Transcript: [[N (transcript)]]\n- Transcript: /x\n")
        #expect(linkingTranscript("# Nota\n", transcript: "N (transcript)")
            == "# Nota\n\n## References\n\n- Transcript: [[N (transcript)]]\n")
        let linked = linkingTranscript("# Nota\n", transcript: "N (transcript)")
        #expect(linkingTranscript(linked, transcript: "N (transcript)") == linked)
    }

    @Test func aNoteWrittenByHandGetsItsTranscriptAndTheCallsProperties() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("filing-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = root.appendingPathComponent("vault")
        let recording = root.appendingPathComponent("Movies/2026-11-09 14-05-00")
        let calls = vault.appendingPathComponent("04 - Work/03 - NOVA/05 - Call")
        for folder in [calls, recording] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try "## NOVA\n- cliente: NOVA (startup)\n- vault: 04 - Work/03 - NOVA\n"
            .write(to: vault.appendingPathComponent(ProjectMap.noteName), atomically: true, encoding: .utf8)
        try "# Call\n\n**Duration:** 30m 10s  \n**Speakers (2):** Ferruccio Bellanti, Lucio Cavallin  \n\n## Transcript\n\n**Lucio Cavallin** [00:01 → 00:05]\n: Ciao.\n"
            .write(to: recording.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
        let note = calls.appendingPathComponent("2026-11-09 - Call Lucio.md")
        try "---\ntags: [riunione]\n---\n\n# Call Lucio\n\nTesto.\n".write(to: note, atomically: true, encoding: .utf8)
        let map = try #require(ProjectMap.load(vault: vault))

        let first = try filingTranscript(recording: recording, note: note, vault: vault, map: map)
        #expect(first.written)
        #expect(first.transcript.path.hasSuffix("04 - Work/03 - NOVA/00_Transcriptions/2026-11-09 - Call Lucio (transcript).md"))
        let text = try String(contentsOf: note, encoding: .utf8)
        #expect(text == """
            ---
            tags: [riunione]
            date: 2026-11-09T14:05
            minutes: 30
            project: NOVA
            client: NOVA
            participants:
              - Ferruccio Bellanti
              - Lucio Cavallin
            transcript: "[[2026-11-09 - Call Lucio (transcript)]]"
            ---

            # Call Lucio

            Testo.

            ## References

            - Transcript: [[2026-11-09 - Call Lucio (transcript)]]

            """)
        #expect(try String(contentsOf: first.transcript, encoding: .utf8).contains("note: \"[[2026-11-09 - Call Lucio]]\""))
        // Once more: nothing changes, the transcript already there stays
        #expect(try !filingTranscript(recording: recording, note: note, vault: vault, map: map).written)
        #expect(try String(contentsOf: note, encoding: .utf8) == text)

        // A folder whose name does not say when: the time is given
        let teams = root.appendingPathComponent("Movies/Contoso-Ovest-Meeting Recording")
        try FileManager.default.createDirectory(at: teams, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: recording.appendingPathComponent("transcript.md"), to: teams.appendingPathComponent("transcript.md"))
        let other = calls.appendingPathComponent("2026-09-24 - Contoso-Ovest.md")
        try "# Contoso-Ovest\n".write(to: other, atomically: true, encoding: .utf8)
        _ = try filingTranscript(recording: teams, note: other, vault: vault, map: map, when: "2026-09-24T10:14")
        #expect(try String(contentsOf: other, encoding: .utf8).hasPrefix("---\ndate: 2026-09-24T10:14\nminutes: 30\n"))
        // A proposal updated after the call: the link only
        let proposal = calls.appendingPathComponent("Proposta v3.md")
        try "# Proposta\n".write(to: proposal, atomically: true, encoding: .utf8)
        _ = try filingTranscript(recording: recording, note: proposal, vault: vault, map: map, properties: false)
        #expect(try String(contentsOf: proposal, encoding: .utf8)
            == "# Proposta\n\n## References\n\n- Transcript: [[Proposta v3 (transcript)]]\n")
    }

    @Test func foldersOfTheSameMeetingLatestFirst() {
        var choices = FolderChoices()
        choices.record(meetings: ["Stand-up piattaforma"], folder: "A/Refinement", date: "2026-11-05")
        choices.record(meetings: ["Altro"], folder: "B", date: "2026-11-06")
        choices.record(meetings: ["Stand-up piattaforma", "Chat"], folder: "A/Stand-up", date: "2026-11-07")
        choices.record(meetings: ["Stand-up piattaforma"], folder: "A/Refinement", date: "2026-11-08")
        #expect(choices.folders(for: ["Stand-up piattaforma"]) == ["A/Refinement", "A/Stand-up"])
        #expect(choices.folders(for: ["Nessuna"]).isEmpty)
    }

    @Test func theLatestByDateEvenWhenTheFileIsOutOfOrder() {
        var choices = FolderChoices()
        choices.record(meetings: ["Stand-up"], folder: "A/Sprint 0/Call", date: "2026-11-18")
        // Written later, but of an older day (as in the real file)
        choices.record(meetings: ["Stand-up"], folder: "A/01 - Refinement", date: "2026-11-09")
        #expect(choices.folders(for: ["Stand-up"]) == ["A/Sprint 0/Call", "A/01 - Refinement"])
    }

    /// A vault with a project split in sprints; each sprint folder made on the day given ("AAAA-MM-GG", at noon).
    private func sprintVault(_ sprints: [(String, String)], extra: [String] = []) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vault-\(UUID())")
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        for (sprint, day) in sprints {
            let folder = root.appendingPathComponent("P/02 - Platform/02 - Foundation/\(sprint)")
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("Call"), withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.creationDate: formatter.date(from: day + " 12:00")!], ofItemAtPath: folder.path)
        }
        for folder in extra {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        return root
    }

    @Test func aSprintFolderMovesToTheLatestSprint() throws {
        let root = try sprintVault([("00 - Sprint 0 - Refinement", "2026-11-19"), ("01 - Sprint 1", "2026-12-01")])
        defer { try? FileManager.default.removeItem(at: root) }
        var choices = FolderChoices()
        choices.record(meetings: ["Refinement"], folder: "P/02 - Platform/02 - Foundation/00 - Sprint 0 - Refinement/Call", date: "2026-11-25")
        #expect(choices.folders(for: ["Refinement"], in: root, day: "2026-12-02") == ["P/02 - Platform/02 - Foundation/01 - Sprint 1/Call"])
        // The first day of the sprint already counts
        #expect(choices.folders(for: ["Refinement"], in: root, day: "2026-12-01") == ["P/02 - Platform/02 - Foundation/01 - Sprint 1/Call"])
        #expect(sprintNumber("00 - Sprint 0 - Refinement") == 0 && sprintNumber("12 - Sprint 12") == 12)
        #expect(sprintNumber("05 - Call") == nil && sprintNumber("01 - Sprintboard") == nil)
    }

    @Test func aCallBeforeTheNewSprintStaysInTheOldOne() throws {
        let root = try sprintVault([("00 - Sprint 0 - Refinement", "2026-11-19"), ("01 - Sprint 1", "2026-12-01")])
        defer { try? FileManager.default.removeItem(at: root) }
        var choices = FolderChoices()
        choices.record(meetings: ["Refinement"], folder: "P/02 - Platform/02 - Foundation/00 - Sprint 0 - Refinement/Call", date: "2026-11-25")
        // A call of 28/11 approved on 2/12
        #expect(choices.folders(for: ["Refinement"], in: root, day: "2026-11-28")
            == ["P/02 - Platform/02 - Foundation/00 - Sprint 0 - Refinement/Call"])
    }

    @Test func aNewSprintWithoutTheSubfolderIsProposedAnyway() throws {
        let root = try sprintVault([("00 - Sprint 0 - Refinement", "2026-11-19")])
        defer { try? FileManager.default.removeItem(at: root) }
        let sprint = root.appendingPathComponent("P/02 - Platform/02 - Foundation/01 - Sprint 1")
        try FileManager.default.createDirectory(at: sprint, withIntermediateDirectories: true)
        var choices = FolderChoices()
        choices.record(meetings: ["Refinement"], folder: "P/02 - Platform/02 - Foundation/00 - Sprint 0 - Refinement/Call", date: "2026-11-25")
        #expect(choices.folders(for: ["Refinement"], in: root, day: nil) == ["P/02 - Platform/02 - Foundation/01 - Sprint 1/Call"])
    }

    @Test func aRememberedFolderThatIsGoneIsLeftOut() throws {
        let root = try sprintVault([("00 - Sprint 0 - Refinement", "2026-11-19")], extra: ["P/03 - Ricerca"])
        defer { try? FileManager.default.removeItem(at: root) }
        var choices = FolderChoices()
        choices.record(meetings: ["Stand-up"], folder: "P/03 - Ricerca", date: "2026-11-10")
        choices.record(meetings: ["Stand-up"], folder: "P/02 - Platform/02 - Foundation/01 - Refinement", date: "2026-11-12")
        choices.record(meetings: ["Stand-up"], folder: "P/02 - Platform/02 - Foundation/00 - Sprint 0 - Refinement/Call", date: "2026-11-19")
        #expect(choices.folders(for: ["Stand-up"], in: root, day: "2026-11-20")
            == ["P/02 - Platform/02 - Foundation/00 - Sprint 0 - Refinement/Call", "P/03 - Ricerca"])
        // Without the vault, as before: what was remembered
        #expect(choices.folders(for: ["Stand-up"]).count == 3)
    }

    @Test func theTreeReachesTheSprintsSubfolders() throws {
        let root = try sprintVault([("00 - Sprint 0 - Refinement", "2026-11-19")], extra: ["P/02 - Platform/02 - Foundation/00 - Sprint 0 - Refinement/Documenti"])
        defer { try? FileManager.default.removeItem(at: root) }
        let tree = folderTree(in: root, under: "P", depth: 4, limit: 60)
        #expect(tree.contains("P/02 - Platform/02 - Foundation/00 - Sprint 0 - Refinement/Call"))
        #expect(tree.contains("P/02 - Platform/02 - Foundation/00 - Sprint 0 - Refinement/Documenti"))
        #expect(!folderTree(in: root, under: "P", depth: 3, limit: 60).contains("P/02 - Platform/02 - Foundation/00 - Sprint 0 - Refinement/Call"))
        #expect(sprintsWithStart(tree, in: root) == ["`P/02 - Platform/02 - Foundation/00 - Sprint 0 - Refinement` (since 2026-11-19)"])
    }

    @Test func embedsKeepOnlyTheFileName() {
        let markdown = "Prima ![[Compliance Coach/2026 piano.jpg]] poi ![[a/b/2026 piano.jpg|400]] e ![[altro.jpg]]"
        #expect(embedsByName(markdown, images: ["01 - Files/Images/X/2026 piano.jpg"])
            == "Prima ![[2026 piano.jpg]] poi ![[2026 piano.jpg|400]] e ![[altro.jpg]]")
    }
}
