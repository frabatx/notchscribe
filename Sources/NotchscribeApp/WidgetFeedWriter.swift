import EngineCore
import EngineMac
import Foundation
import WidgetFeed
import WidgetKit

/// Keeps the board widget's list up to date: the open tasks, with who "me" is settled, written where the widget
/// may read them (the widget cannot read the board). Only when something changed, then the widget is asked to
/// draw again.
enum WidgetFeedWriter {
    static func list(tasks: [BoardTask], recorder: String) -> TodayList {
        TodayList(tasks: tasks.map { ($0.id, $0.title, $0.status, $0.due, $0.assignees) }, isMe: { sameName($0, recorder) })
    }

    static func update(tasks: [BoardTask], recorder: String) {
        let list = list(tasks: tasks, recorder: recorder)
        let file = TodayList.file(home: FileManager.default.homeDirectoryForCurrentUser)
        guard TodayList.read(from: file) != list else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try list.data().write(to: file, options: .atomic)
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            AppLog.write("widget: can't write \(file.path): \(error.localizedDescription)")
        }
    }
}
