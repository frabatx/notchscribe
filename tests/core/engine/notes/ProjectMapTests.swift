import EngineCore
import Foundation
import Testing

@Suite struct ProjectMapTests {
    let map = ProjectMap.parse("""
        # Mappa progetti e persone

        Formato: una sezione `##` per progetto.

        ## Compliance Coach
        - cliente: ACME
        - etichetta: acme-reg
        - parole: Compliance Coach, Comp Coach, KT, Pegaso
        - riunioni Teams: [INT] ACME | SYNC - Compcoach
        - persone: Piero Galassi Righi, Vittoria Fulvia Pellizzer, Arnaldo Pavesini (da confermare)
        - vault: 04 - Work/Acme/07 - Compliance coach
        - codice: ~/codice/acme/compliance-coach

        ## AI Platform Condor
        - cliente: Fornaci / Condor Industries
        - etichetta: fornaci
        - parole: Condor, Fornaci
        - persone: Emiliano Fanti, Melchior Negri
        - vault: 04 - Work/Fornaci

        ## NOVA
        - etichetta: nova
        - parole: NOVA, Brio
        - persone: Lucio Cavallin
        - vault: 04 - Work/03 - NOVA
        """)

    @Test func mapIsReadFromTheVaultNote() {
        #expect(map.projects.map(\.name) == ["Compliance Coach", "AI Platform Condor", "NOVA"])
        let compcoach = map.projects[0]
        #expect(compcoach.client == "ACME" && compcoach.tag == "acme-reg")
        #expect(compcoach.people == ["Piero Galassi Righi", "Vittoria Fulvia Pellizzer", "Arnaldo Pavesini"])
        #expect(compcoach.meetings == ["[INT] ACME | SYNC - Compcoach"])
        #expect(map.project(ofNote: "04 - Work/Fornaci/2026-10-27 - Call.md")?.name == "AI Platform Condor")
        #expect(map.project(ofNote: "04 - Work/_Inbox riunioni/2026-10-29 - Sync.md") == nil)
    }

    @Test func titleAndPeopleSayTheProject() {
        #expect(map.guess(title: "Compliance Coach: sessione tecnica")?.project.name == "Compliance Coach")
        #expect(map.guess(title: "Call Melchior - evaluation Condor")?.project.name == "AI Platform Condor")
        // The people in the call say it when the title does not, also as Teams writes them, surname first
        #expect(map.guess(title: "Allineamento", people: ["Lucio Cavallin"])?.project.name == "NOVA")
        #expect(map.guess(title: "Allineamento", people: ["Galassi Righi Piero"])?.project.name == "Compliance Coach")
        #expect(sameName("Folloni Cesario", "Cesario Folloni") && !sameName("Cesario Folloni", "Cesario Rossi"))
        #expect(nameOrders("Donati Maria Serena") == ["Donati Maria Serena", "Maria Serena Donati", "Serena Donati Maria"])
        #expect(map.guess(title: "Allineamento settimanale") == nil)
        // A known meeting wins over a stray word
        #expect(map.guess(title: "[INT] ACME | SYNC - Compcoach con Brio")?.project.name == "Compliance Coach")
        // Whole words only: "KT" is not in "market"
        #expect(map.guess(title: "market update") == nil)
    }

    @Test func meetingNamesComeFromTeamsWindowTitles() {
        // As Teams writes them
        let titles = [
            "Microsoft Teams", "Window", "Teams NRC",
            "Compliance Coach: sessione tecnica | Contoso | utente@example.com",
            "Chat | Piero Galassi Righi, Vittoria Fulvia Pellizzer | Contoso | utente@example.com",
            "Calendario | Contoso | utente@example.com",
        ]
        #expect(meetingTitles(fromWindowTitles: titles) == ["Compliance Coach: sessione tecnica"])
        let context = callContext(map: map, titles: ["Piero Galassi Righi", "Compliance Coach: sessione tecnica"], people: [])
        #expect(context.meeting == "Compliance Coach: sessione tecnica" && context.project?.name == "Compliance Coach")
        #expect(callContext(map: map, titles: [], people: ["Emiliano Fanti"]).project?.name == "AI Platform Condor")
    }

    @Test func notesBeforeTheCallComeFromTheSameMeetingThenTheProject() throws {
        let vault = FileManager.default.temporaryDirectory.appendingPathComponent("vault-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: vault) }
        let write = { (path: String, text: String) in
            let url = vault.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        try write("04 - Work/Acme/07 - Compliance coach/2026-10-20 - Vecchia nota.md", "niente")
        try write("04 - Work/Acme/07 - Compliance coach/2026-10-28 - Piano KRON.md", "con Piero Galassi Righi")
        try write("04 - Work/_Inbox riunioni/2026-10-29 - Sync Compliance Coach.md", "**Riunione Teams:** \"[INT] ACME - 30 OTTOBRE\"")
        try write("04 - Work/03 - NOVA/2026-10-30 - Brio MVP.md", "Lucio Cavallin")
        try write("04 - Work/03 - NOVA/Indice.md", "senza data")
        let compcoach = map.projects[0]
        let notes = relatedNotes(vault: vault, map: map, project: compcoach, meeting: "[INT] ACME - 30 OTTOBRE", people: [])
        #expect(notes.map(\.title) == ["Sync Compliance Coach", "Piano KRON", "Vecchia nota"])
        #expect(notes.map(\.reason) == ["same meeting", "project", "project"])
        let withPeople = relatedNotes(vault: vault, map: map, project: nil, meeting: "Sync", people: ["Lucio Cavallin"])
        #expect(withPeople.map(\.title) == ["Brio MVP"] && withPeople.first?.reason == "with Lucio Cavallin")
    }
}

@Suite struct BriefingTests {
    @Test func noteHighlightsComeFromItsSections() {
        let note = """
            # 2026-10-29 - Aggiornamento piano

            ## Riassunto

            I primi 5 minuti sono saluti. Dal minuto 5 Vittoria rilegge il piano punto per punto.

            ![[immagine.jpg]]

            ## Decisioni sul piano

            - **Chiuse:** prove sul campione
            - **Avanzamento:** circa metà

            ## Action item

            - [ ] Ferruccio: aggiornare il foglio dei tempi ([[KRON|tempi KRON]])
            - [x] Piero: già fatto
            - [ ] Piero: scrivere l'elenco delle priorità

            ## Riferimenti

            - [[Altra nota]]
            """
        let highlights = noteHighlights(note)
        #expect(highlights.summary == "I primi 5 minuti sono saluti. Dal minuto 5 Vittoria rilegge il piano punto per punto.")
        #expect(highlights.decisions == ["Chiuse: prove sul campione", "Avanzamento: circa metà"])
        #expect(highlights.actions == ["Ferruccio: aggiornare il foglio dei tempi (tempi KRON)", "Piero: scrivere l'elenco delle priorità"])
        #expect(noteHighlights("# Solo un titolo\n\ntesto").isEmpty)
    }

    @Test func briefingLinesAreReadByTheirSign() {
        // As Claude Sonnet answered on 31/10, with a stray line and the emoji form of the warning sign
        let answer = """
            Ecco il briefing:
            ↩︎ 29/10: prova sul campione in corso (circa metà)
            - ⏳ Con Piero: l'elenco dei casi, ancora in attesa
            💬 Chiedere a Piero della prova 7
            ⚠️ Archivio: seconda prova rinviata a dopo il rilascio
            """
        let lines = Briefing.parse(answer).lines
        #expect(lines.map(\.kind) == [.whereWeWere, .open, .say, .careful])
        #expect(lines[1].text == "Con Piero: l'elenco dei casi, ancora in attesa")
        let prompt = Briefing.prompt(
            meeting: "[INT] ACME | SYNC - Compcoach", project: nil, people: ["Piero Galassi Righi"],
            notes: [(RelatedNote(date: "2026-10-29", title: "Sync", path: "a.md", reason: "stessa riunione"),
                     NoteHighlights(summary: "Riassunto breve", decisions: ["Deciso X"], actions: []))],
            tasks: [BoardTask(title: "Mandare lo schema", assignees: ["Piero Galassi Righi"], due: "2026-11-04")],
            recorder: "Ferruccio Bellanti", today: "2026-10-31")
        #expect(prompt.contains("«[INT] ACME | SYNC - Compcoach»") && prompt.contains("### 2026-10-29 · Sync (stessa riunione)") && prompt.contains("Write in English"))
        #expect(prompt.contains("- Mandare lo schema (for Piero Galassi Righi, To Do, by 2026-11-04)"))
    }

    @Test func callTasksAreOfTheProjectOrOfThePeople() {
        let map = ProjectMap.parse("## Compliance Coach\n- etichetta: acme-reg\n")
        let tasks = [
            BoardTask(id: "TASK-1", title: "A", assignees: ["Ferruccio Bellanti"], labels: ["acme-reg"]),
            BoardTask(id: "TASK-2", title: "B", assignees: ["Piero Galassi Righi"], labels: ["nova"]),
            BoardTask(id: "TASK-3", title: "C", status: "Done", assignees: ["Piero Galassi Righi"], labels: ["acme-reg"]),
            BoardTask(id: "TASK-4", title: "D", assignees: ["Lucio Cavallin"], labels: ["nova"]),
        ]
        #expect(callTasks(tasks, project: map.projects.first, people: ["Galassi Righi Piero"]).map(\.title) == ["A", "B"])
    }

    @Test func markedMomentsCarryTheRecordersNote() {
        let result = EngineResult(
            title: "Call", date: nil, duration: 120, offset: 0, words: [],
            turns: [SpeakerTurn(speaker: "S1", start: 50, end: 70)],
            utterances: [Utterance(speaker: "S1", start: 50, end: 70, text: "il preventivo è pronto")],
            voiceNames: [:], speaking: [], participants: [], recorder: nil, frames: [],
            markers: [MarkerEntry(time: 60, note: "budget!"), MarkerEntry(time: 100)], timings: [:])
        let markdown = MarkdownWriter.render(result)
        #expect(markdown.contains("- **[01:00]** Recorder's note: «budget!». **Voice 1**: il preventivo è pronto"))
        // Without a note, only what was said around it (here the line that ended 30 seconds before)
        #expect(markdown.contains("- **[01:40]** **Voice 1**: il preventivo è pronto"))
    }
}
