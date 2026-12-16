import Foundation

/// The open tasks as the board widget shows them. The app writes this list into a folder the widget may read:
/// the widget lives in a sandbox and cannot read the board's folder or the settings, so who "me" is is settled here, by
/// the app. The widget only groups the tasks by the day it draws them on.
public struct TodayList: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        /// The column: "To Do", "In Progress" or "Waiting"
        public var status: String
        /// yyyy-MM-dd
        public var due: String?
        /// For the recorder
        public var mine: Bool
        /// The first name of the first person it is for other than the recorder
        public var person: String?

        public init(
            id: String, title: String, status: String, due: String? = nil, mine: Bool, person: String? = nil
        ) {
            self.id = id
            self.title = title
            self.status = status
            self.due = due
            self.mine = mine
            self.person = person
        }

        var number: Int { Int(id.split(separator: "-").last ?? "") ?? 0 }
    }

    /// What the widget draws, as "Today" in the panel: mine late or due today, mine in progress, what waits for others.
    public struct Groups: Equatable, Sendable {
        public var late: [Item]
        public var dueToday: [Item]
        public var doing: [Item]
        public var waiting: [Item]

        /// Due today first, then the late ones (by date, then by number): today's must not fall out of the list
        public var urgent: [Item] { dueToday + late }
    }

    public static let doing = "In Progress"
    public static let waiting = "Waiting"
    public static let done = "Done"

    public var items: [Item]

    public init(items: [Item]) {
        self.items = items
    }

    /// The board's tasks, but the done ones: `isMe` tells the recorder's name.
    public init(tasks: [(id: String, title: String, status: String, due: String?, assignees: [String])], isMe: (String) -> Bool) {
        items = tasks.filter { $0.status != Self.done }.map { task in
            let other = task.assignees.first { !isMe($0) }
            return Item(
                id: task.id, title: task.title, status: task.status, due: task.due, mine: task.assignees.contains(where: isMe),
                person: other.flatMap { $0.split(separator: " ").first.map(String.init) })
        }
    }

    /// The same rule as "Today" in the panel (TodayView): change them together.
    public func groups(today: String) -> Groups {
        let mine = items.filter { $0.mine && $0.status != Self.waiting }
        let urgent = mine.filter { ($0.due ?? "9999") <= today }
            .sorted { ($0.due ?? "", $0.number) < ($1.due ?? "", $1.number) }
        let doing = mine.filter { $0.status == Self.doing && !urgent.contains($0) }
        let waiting = items.filter { $0.status == Self.waiting || !$0.mine }
        return Groups(
            late: urgent.filter { ($0.due ?? "") < today }, dueToday: urgent.filter { $0.due == today }, doing: doing,
            waiting: waiting)
    }

    // MARK: - The file

    /// `~/Library/Application Support/notchscribe/widget/oggi.json`: the only folder the widget may read.
    /// `home` is the real one: inside the sandbox the home directory is the widget's container.
    public static func file(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/notchscribe/widget/oggi.json")
    }

    public static func read(from url: URL) -> TodayList? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(TodayList.self, from: data)
    }

    public func data() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data()
    }

    /// yyyy-MM-dd of `date`, here: the board's dates are written like that.
    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// For the gallery's preview before the app has written the list, and for the widget while it loads.
    public static func example(on date: Date) -> TodayList {
        TodayList(items: [
            Item(id: "TASK-1", title: "Send the call recap", status: "To Do", due: day(date), mine: true),
            Item(id: "TASK-2", title: "Prepare the slides for Thursday", status: doing, mine: true),
            Item(id: "TASK-3", title: "Review the proposal", status: waiting, mine: false, person: "Luca"),
        ])
    }
}
