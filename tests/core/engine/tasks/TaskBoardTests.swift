import EngineCore
import Foundation
import Testing

@Suite struct TaskBoardTests {
    @Test func noteReferencesKeepTheSelectedDestination() throws {
        let local = URL(fileURLWithPath: "/tmp/Example & demo #1.md")
        let plain = BoardTask.noteLink(local, obsidian: false)
        #expect(plain == local)
        #expect(BoardTask.notePath(plain.absoluteString) == local.path)
        let vault = BoardTask.noteLink(local, obsidian: true)
        #expect(vault.scheme == "obsidian")
        #expect(BoardTask.notePath(vault.absoluteString) == local.path)
        let web = try #require(URL(string: "https://example.org/demo"))
        #expect(BoardTask.noteLink(web, obsidian: true) == web)
        #expect(BoardTask.notePath(web.absoluteString) == nil)
    }

    func board() throws -> TaskBoard {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("compiti-\(UUID().uuidString)")
        let board = TaskBoard(folder: folder)
        try board.prepare(labels: ["acme-reg", "nova"])
        return board
    }

    @Test func tasksAreBacklogFilesAndComeBackTheSame() throws {
        let board = try board()
        defer { try? FileManager.default.removeItem(at: board.folder) }
        let first = try board.add(BoardTask(
            title: "Mandare a Piero lo schema: prima e seconda parte", status: "Waiting",
            assignees: ["Piero Galassi Righi"], labels: ["acme-reg"], due: "2026-11-04", priority: "high",
            references: ["obsidian://open?path=%2FUsers%2Fx%2Fnota.md"], description: "Dalla call del 2/11: «l'ha detto Piero»"))
        let second = try board.add(BoardTask(title: "Rivedere il deck Brio", assignees: ["Ferruccio Bellanti"], labels: ["nova"]))
        #expect(first.id == "TASK-1" && second.id == "TASK-2")
        #expect(first.fileName == "task-1 - Mandare-a-Piero-lo-schema-prima-e-seconda-parte.md")
        let text = try String(contentsOf: board.tasksFolder.appendingPathComponent(first.fileName), encoding: .utf8)
        #expect(text.hasPrefix("---\nid: TASK-1\ntitle: 'Mandare a Piero lo schema: prima e seconda parte'\n"))
        #expect(text.contains("assignee:\n  - '@Piero Galassi Righi'\n"))
        #expect(text.contains("<!-- SECTION:DESCRIPTION:BEGIN -->\nDalla call del 2/11: «l'ha detto Piero»\n"))
        let loaded = board.load()
        #expect(loaded.map(\.id) == ["TASK-1", "TASK-2"])
        var back = loaded[0]
        #expect(back.title == first.title && back.assignees == ["Piero Galassi Righi"] && back.due == "2026-11-04")
        #expect(back.description == "Dalla call del 2/11: «l'ha detto Piero»" && back.references == first.references)
        #expect(back.isAssigned(to: "Galassi Righi Piero") && back.isLate(today: "2026-11-05") && !back.isLate(today: "2026-11-04"))
        back.status = "Done"
        try board.save(back)
        #expect(board.find("task-1")?.status == "Done" && board.find("1")?.updated != nil)
        #expect(FileManager.default.fileExists(atPath: board.folder.appendingPathComponent("backlog/config.yml").path))
    }

    @Test func aBoardThatCantBeReadIsAnErrorNotAnEmptyBoard() throws {
        let board = try board()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: board.tasksFolder.path)
            try? FileManager.default.removeItem(at: board.folder)
        }
        try board.add(BoardTask(title: "Mandare il piano a Lucio", assignees: ["Sara Neri"]))
        try Data([0xFF, 0xFE, 0x00]).write(to: board.tasksFolder.appendingPathComponent("task-9 - rotto.md"))
        // A file that is not text is not a task, as in load()
        #expect(try board.loadChecked().map(\.id) == ["TASK-1"])
        // A board never made is empty
        #expect(try TaskBoard(folder: board.folder.appendingPathComponent("mai-fatta")).loadChecked().isEmpty)
        // A folder that can't be opened is an error (load() would say "no tasks")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: board.tasksFolder.path)
        #expect(board.load().isEmpty)
        #expect(throws: (any Error).self) { try board.loadChecked() }
    }

    @Test func aFileWrittenByBacklogMdIsReadAndItsExtrasKept() throws {
        // As in Backlog.md's own repository
        let text = """
            ---
            id: BACK-208
            title: Add paste-as-markdown support in Web UI
            status: To Do
            assignee: []
            created_date: '2025-07-26'
            labels:
              - web-ui
              - enhancement
            dependencies: []
            priority: medium
            ordinal: 3000
            ---

            ## Description

            Implement automatic conversion of rich text content to markdown

            ## Acceptance Criteria

            - [ ] Rich text content pasted is converted
            """
        let task = try #require(TaskBoard.parse(text))
        #expect(task.id == "BACK-208" && task.number == 208 && task.status == "To Do" && task.assignees.isEmpty)
        #expect(task.labels == ["web-ui", "enhancement"] && task.priority == "medium" && task.created == "2025-07-26")
        #expect(task.description == "Implement automatic conversion of rich text content to markdown")
        let again = TaskBoard.serialize(task)
        #expect(again.contains("ordinal: 3000") && again.contains("## Acceptance Criteria\n\n- [ ] Rich text content pasted is converted"))
        #expect(TaskBoard.parse(again)?.description == task.description)
    }

    @Test func textWrittenByHandBeforeTheDescriptionIsKept() throws {
        let board = try board()
        defer { try? FileManager.default.removeItem(at: board.folder) }
        let context = "## Context\n\nChiesto da Lucio Cavallin nella call del 3/12:\n  - prima la bozza, poi il deck"
        let withDescription = """
            ---
            id: TASK-4
            title: 'Rivedere il deck Brio'
            status: 'To Do'
            assignee: []
            created_date: '2026-12-03 10:00'
            labels: []
            dependencies: []
            ---

            \(context)

            ## Description

            <!-- SECTION:DESCRIPTION:BEGIN -->
            Le slide 4-7
            <!-- SECTION:DESCRIPTION:END -->

            ## Implementation Notes

            Bozza in cartella
            """
        let withoutDescription = """
            ---
            id: TASK-5
            title: 'Chiamare il fornitore'
            status: 'To Do'
            assignee: []
            created_date: '2026-12-03 11:00'
            labels: []
            dependencies: []
            ---

            Scritto a mano, senza descrizione.

            ## Notes

            Numero nella nota del 3/12
            """
        try withDescription.write(to: board.tasksFolder.appendingPathComponent("task-4 - Rivedere-il-deck-Brio.md"), atomically: true, encoding: .utf8)
        try withoutDescription.write(to: board.tasksFolder.appendingPathComponent("task-5 - Chiamare-il-fornitore.md"), atomically: true, encoding: .utf8)
        var four = try #require(board.find("TASK-4"))
        #expect(four.preamble == context && four.description == "Le slide 4-7" && four.rest == "## Implementation Notes\n\nBozza in cartella")
        four.close(reason: "deck mandato il 9/12", on: Date(timeIntervalSince1970: 1_765_300_000))
        try board.save(four)
        let saved = try String(contentsOf: board.tasksFolder.appendingPathComponent(four.fileName), encoding: .utf8)
        #expect(saved.contains("---\n\n" + context + "\n\n## Description\n\n<!-- SECTION:DESCRIPTION:BEGIN -->\nLe slide 4-7\n\n"))
        #expect(saved.hasSuffix("<!-- SECTION:DESCRIPTION:END -->\n\n## Implementation Notes\n\nBozza in cartella\n"))
        let back = try #require(board.find("TASK-4"))
        #expect(back.isDone && back.preamble == context && back.rest == four.rest && back.description == four.description)
        // Without a description section the whole text stays, before the one written back, and comes back the same
        var five = try #require(board.find("TASK-5"))
        let text = "Scritto a mano, senza descrizione.\n\n## Notes\n\nNumero nella nota del 3/12"
        #expect(five.preamble == text && five.description.isEmpty && five.rest.isEmpty)
        five.status = "In Progress"
        try board.save(five)
        let again = try #require(board.find("TASK-5"))
        #expect(again.status == "In Progress" && again.preamble == text && again.description.isEmpty && again.rest.isEmpty)
        let file = try String(contentsOf: board.tasksFolder.appendingPathComponent(five.fileName), encoding: .utf8)
        #expect(file.contains("---\n\n" + text + "\n\n## Description\n"))
    }

    @Test func theTodoNoteMovesToTheBoard() {
        let note = """
            ### Compliance Coach

            - [ ] Correzione 12, aggiungere al controllo il caso dei duplicati #acme-reg
            - [x] Fatto da tempo #acme-reg
            - [ ] Ambiente di prova: impostare la variabile CI DEMO_SERVER_ID del progetto base all'id del server srv-demo-003, poi Run pipeline su prova 📅 2026-09-29 ⏫ #acme-reg
            - [ ] Chiamare il fornitore 📅 2026-11-02 🔼 #nova
            """
        let tasks = tasksFromTodoNote(note, owner: "Ferruccio Bellanti")
        #expect(tasks.count == 3)
        #expect(tasks[0].title == "Correzione 12, aggiungere al controllo il caso dei duplicati" && tasks[0].labels == ["acme-reg"])
        #expect(tasks[1].title == "Ambiente di prova: impostare la variabile CI DEMO_SERVER_ID del progetto base all'id del server srv-demo-003")
        #expect(tasks[1].due == "2026-09-29" && tasks[1].priority == "high" && tasks[1].description.hasSuffix("Run pipeline su prova"))
        #expect(tasks[2].priority == "medium" && tasks[2].labels == ["nova"] && tasks[2].assignees == ["Ferruccio Bellanti"])
    }

    @Test func aClosedTaskKeepsWhyAndWhere() throws {
        let board = try board()
        defer { try? FileManager.default.removeItem(at: board.folder) }
        let note = "/Users/x/obsidian/Call/2026-11-12 - Stand-up.md"
        var task = try board.add(BoardTask(
            title: "Avviare la prova di caricamento", assignees: ["Ferruccio Bellanti"], labels: ["fornaci"],
            references: [BoardTask.noteLink("/Users/x/obsidian/Call/2026-11-10 - Refinement.md")],
            description: "Dalla call: 2026-11-10 - Refinement"))
        let day = try #require(ISO8601DateFormatter().date(from: "2026-11-14T10:00:00Z"))
        task.close(reason: "partita, detto nello stand-up del 12/11", note: note, on: day)
        try board.save(task)
        let back = try #require(board.find(task.id))
        #expect(back.isDone)
        #expect(back.description == "Dalla call: 2026-11-10 - Refinement\n\nClosed on 14/11/2026: partita, detto nello stand-up del 12/11")
        #expect(back.references.count == 2 && BoardTask.notePath(back.references[1]) == note)

        // Without a reason it only changes column; the same note is not added twice
        var plain = BoardTask(title: "x", references: [BoardTask.noteLink(note)])
        plain.close(reason: "  ", note: note)
        #expect(plain.isDone && plain.description.isEmpty && plain.references.count == 1)
    }

    @Test func theJsonListGivesTheNotesAsPaths() throws {
        let task = BoardTask(
            id: "TASK-7", title: "Mandare lo schema", status: "Waiting", assignees: ["Piero Galassi Righi"],
            labels: ["acme-reg"], created: "2026-11-02 10:00", due: "2026-11-04",
            references: [BoardTask.noteLink("/Users/x/Vault/2026-11-02 - Call Piero, schema e più.md"), "https://example.com/doc"],
            description: "«l'ha detto Piero»")
        let json = TaskSummary.json([task])
        let back = try JSONDecoder().decode([TaskSummary].self, from: Data(json.utf8))
        #expect(back.count == 1 && back[0].id == "TASK-7" && back[0].assignees == ["Piero Galassi Righi"])
        #expect(back[0].notes == ["/Users/x/Vault/2026-11-02 - Call Piero, schema e più.md"])
        #expect(back[0].links == ["https://example.com/doc"] && back[0].due == "2026-11-04")
        #expect(json.contains("\"notes\" : [\n      \"/Users/x/Vault/"))
    }
}

@Suite struct TaskCheckTests {
    @Test func claudeAnswerIsReadEvenInsideACodeBlock() throws {
        // As Claude Haiku answered on 30/10 for «mandare lo schema a Piero»
        let answer = """
            ```json
            {
              "complete": false,
              "task": {"title": "inviare lo schema", "person": "Ferruccio Bellanti", "project": "acme-reg", "due": null},
              "questions": [
                {"question": "Quale schema devi inviare?", "proposal": "Schema della base di dati"},
                {"question": "Entro quando?", "proposal": "Entro domani 31/10/2026"}
              ]
            }
            ```
            """
        let check = try #require(TaskCheck.parse(answer, recorder: "Ferruccio Bellanti"))
        #expect(!check.complete && check.questions.count == 2 && check.questions[0].proposal == "Schema della base di dati")
        #expect(check.task.title == "Inviare lo schema" && check.task.labels == ["acme-reg"] && check.task.due == nil)

        let done = try #require(TaskCheck.parse(
            #"Ecco: {"complete": true, "task": {"title": "Chiamare il fornitore", "person": "", "project": "nova", "due": "2026-10-30"}, "questions": []}"#,
            recorder: "Ferruccio Bellanti"))
        #expect(done.complete && done.task.assignees == ["Ferruccio Bellanti"] && done.task.due == "2026-10-30")
        #expect(TaskCheck.parse("non so", recorder: "x") == nil)
    }

    @Test func promptSaysWhatIsAlreadyChosen() {
        let map = ProjectMap.parse("## NOVA\n- etichetta: nova\n- persone: Lucio Cavallin\n- parole: Brio\n")
        let prompt = TaskCheck.prompt(
            text: "mandare il deck", recorder: "Ferruccio Bellanti", today: Date(timeIntervalSince1970: 1_793_350_000),
            decided: .init(project: "nova"), map: map, people: ["Piero Galassi Righi"])
        #expect(prompt.contains("«mandare il deck»") && prompt.contains("Already chosen: project: nova"))
        #expect(prompt.contains("- nova: NOVA; people: Lucio Cavallin; keywords: Brio") && prompt.contains("Piero Galassi Righi"))
    }
}

@Suite struct SameTaskTests {
    @Test func sameWorkWrittenOncePerPerson() {
        // As the assistant may write it: one for each, each naming the other
        let mine = "Preparare con Melchior le istruzioni per l’avvio della demo"
        let his = "Preparare con Ferruccio le istruzioni per l’avvio della demo"
        #expect(sameTask(mine, people: ["Ferruccio Bellanti"], his, people: ["Melchior Negri"]))
        #expect(taskTitle(mine, without: ["Ferruccio Bellanti", "Melchior Negri"])
            == "Preparare le istruzioni per l’avvio della demo")
    }

    @Test func namesInAnyOrderAndCase() {
        #expect(taskTitle("Rivedere il piano insieme a Negri Melchior", without: ["Melchior Negri"]) == "Rivedere il piano")
        #expect(taskTitle("Parlare CON melchior del budget", without: ["Melchior Negri"]) == "Parlare del budget")
        #expect(sameTask("Mandare la stima", people: ["Elio Rossi"], "mandare la stima ", people: ["Luca Bianchi"]))
    }

    @Test func otherPeopleAndOtherWorkStayApart() {
        // «con Luca»: Luca does not do it, so it is part of the task
        #expect(!sameTask("Preparare la demo con Luca", people: ["Ferruccio Bellanti"], "Preparare la demo",
                          people: ["Melchior Negri"]))
        #expect(!sameTask("Preparare con Melchior la demo", people: ["Ferruccio Bellanti"],
                          "Preparare con Ferruccio il budget", people: ["Melchior Negri"]))
        // A name inside another word is not touched
        #expect(taskTitle("Parlare con Marcone del contratto", without: ["Marco Rossi"]) == "Parlare con Marcone del contratto")
    }
}
