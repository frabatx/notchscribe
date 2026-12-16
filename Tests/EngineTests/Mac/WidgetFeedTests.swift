import EngineCore
import Foundation
import Testing
import WidgetFeed

@Suite struct WidgetFeedTests {
    let me = "Ferruccio Bellanti"

    func list() -> TodayList {
        TodayList(tasks: [
            ("TASK-1", "In ritardo dal 10", "To Do", "2026-11-10", [me]),
            ("TASK-2", "Di oggi", "In Progress", "2026-11-23", ["Bellanti Ferruccio"]),
            ("TASK-3", "In ritardo dal 9", "To Do", "2026-11-09", [me]),
            ("TASK-4", "In corso senza data", "In Progress", nil, [me]),
            ("TASK-5", "Domani", "To Do", "2026-11-24", [me]),
            ("TASK-6", "Lo aspetto da Luca", "Waiting", "2026-11-01", [me, "Luca Tornabuoni"]),
            ("TASK-7", "Per Piero", "To Do", nil, ["Piero Galassi Righi"]),
            ("TASK-8", "Già fatto", "Done", "2026-11-01", [me]),
        ], isMe: { sameName($0, me) })
    }

    @Test func groupsAreThoseOfTodayInThePanel() {
        let groups = list().groups(today: "2026-11-23")
        #expect(groups.late.map(\.id) == ["TASK-3", "TASK-1"])
        #expect(groups.dueToday.map(\.id) == ["TASK-2"])
        // Today's first: they must not fall out of a short list
        #expect(groups.urgent.map(\.id) == ["TASK-2", "TASK-3", "TASK-1"])
        #expect(groups.doing.map(\.id) == ["TASK-4"])
        #expect(groups.waiting.map(\.id) == ["TASK-6", "TASK-7"])
    }

    @Test func theListKeepsWhatTheWidgetNeeds() {
        let items = list().items
        #expect(!items.contains { $0.id == "TASK-8" })
        #expect(items.first { $0.id == "TASK-2" }?.mine == true)  // the name the other way round is still me
        #expect(items.first { $0.id == "TASK-6" }?.person == "Luca")
        #expect(items.first { $0.id == "TASK-7" }?.mine == false)
        #expect(items.first { $0.id == "TASK-7" }?.person == "Piero")
    }

    @Test func theFileComesBackTheSame() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("widget-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let file = TodayList.file(home: home)
        #expect(file.path.hasSuffix("/Library/Application Support/notchscribe/widget/oggi.json"))
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try list().data().write(to: file)
        #expect(TodayList.read(from: file) == list())
        #expect(TodayList.read(from: home.appendingPathComponent("manca.json")) == nil)
    }

    @Test func dayIsWrittenAsOnTheBoard() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        let date = calendar.date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 23, minute: 30))!
        #expect(TodayList.day(date, calendar: calendar) == "2026-03-05")
    }
}
