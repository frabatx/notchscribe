import EngineCore
import Foundation
import Testing

@Suite struct CallClosesTasksTests {
    private func task(_ number: Int, _ title: String, status: String = "To Do", project: String = "nova",
                      created: String, people: [String] = ["Ferruccio Bellanti"]) -> BoardTask {
        BoardTask(id: "TASK-\(number)", title: title, status: status, assignees: people, labels: [project], created: created)
    }

    @Test func theCallSeesTheOpenTasksOfItsProjectNewestFirst() {
        let tasks = [
            task(3, "Mandare il piano a Lucio", created: "2026-11-20 10:00"),
            task(7, "Preparare lo schema degli ambienti", status: "In Progress", created: "2026-11-25 16:00"),
            task(8, "Rivedere le stime", status: "Waiting", created: "2026-11-25 16:00", people: ["Lucio Cavallin"]),
            task(5, "Chiudere il contratto", status: "Done", created: "2026-11-22 09:00"),
            task(6, "Allineare ACME", project: "acme", created: "2026-11-24 09:00"),
        ]
        #expect(tasksACallMayClose(tasks, project: "nova").map(\.id) == ["TASK-8", "TASK-7", "TASK-3"])
        #expect(tasksACallMayClose(tasks, project: "nova", limit: 1).map(\.id) == ["TASK-8"])
        #expect(tasksACallMayClose(tasks, project: "").isEmpty)
        #expect(tasksACallMayCloseText(Array(tasks.prefix(1)))
            == "- TASK-3 · Mandare il piano a Lucio · for Ferruccio Bellanti · since 2026-11-20 · To Do")
    }

    @Test func aTaskClosedByACallSaysWhichCallAndWhy() {
        var open = task(3, "Mandare il piano a Lucio", created: "2026-11-20 10:00")
        let note = "/vault/NOVA/2026-12-04 - Stand-up NOVA.md"
        open.close(reason: callCloseReason(note: "2026-12-04 - Stand-up NOVA", why: " Ferruccio dice di averlo mandato ieri "),
                   note: note, on: DateComponents(calendar: .current, year: 2026, month: 12, day: 4).date!)
        #expect(open.isDone)
        #expect(open.description == "Closed on 04/12/2026: from the call «2026-12-04 - Stand-up NOVA»: Ferruccio dice di averlo mandato ieri")
        #expect(open.references == [BoardTask.noteLink(note)])
        #expect(callCloseReason(note: "N", why: nil) == "from the call «N»")
    }

    @Test func withTheNotesInItalianTheTaskSaysItInItalian() {
        var open = task(3, "Mandare il piano a Lucio", created: "2026-11-20 10:00")
        open.close(reason: callCloseReason(note: "2026-12-04 - Stand-up NOVA", why: "già mandato", language: .italian),
                   on: DateComponents(calendar: .current, year: 2026, month: 12, day: 4).date!, language: .italian)
        #expect(open.description == "Chiuso il 04/12/2026: dalla call «2026-12-04 - Stand-up NOVA»: già mandato")
        #expect(NoteLanguage.italian.taskFromCall == "Dalla call: " && NoteLanguage.english.taskFromCall == "From the call: ")
    }
}
