import EngineCore
import Foundation
import Testing

@Suite struct TasksFromCallTests {
    @Test func theSameTitleForAnotherProjectIsAnotherTask() {
        let board = [
            BoardTask(id: "TASK-1", title: "Send the report", labels: ["alfa"]),
            BoardTask(id: "TASK-2", title: "Book the room", status: BoardStatus.done, labels: ["beta"]),
            BoardTask(id: "TASK-3", title: "Call the supplier"),
        ]
        #expect(isAlreadyOpen(title: "Send the report", project: "alfa", among: board))
        #expect(isAlreadyOpen(title: "Send the report", project: "Alfa", among: board))
        #expect(!isAlreadyOpen(title: "Send the report", project: "beta", among: board))
        // Without a project it may be the one of Alfa: not added twice
        #expect(isAlreadyOpen(title: "Send the report", project: nil, among: board))
        #expect(isAlreadyOpen(title: "Send the report", project: "", among: board))
        // A task done before may come back
        #expect(!isAlreadyOpen(title: "Book the room", project: "beta", among: board))
        // One on the board without a project may be any
        #expect(isAlreadyOpen(title: "Call the supplier", project: "gamma", among: board))
    }

    @Test func projectsMatchByTagOrWhenOneIsMissing() {
        #expect(sameProject("alfa", "ALFA "))
        #expect(sameProject(nil, "alfa"))
        #expect(sameProject("", "alfa"))
        #expect(!sameProject("alfa", "beta"))
    }
}
