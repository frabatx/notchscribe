import Darwin
import SwiftUI
import WidgetFeed
import WidgetKit

/// The board widget: the list the app writes (see WidgetFeedWriter), drawn by BoardWidgetView. The app asks
/// for a new drawing when the board changes; the widget also draws again every quarter of an hour and at midnight,
/// when "today" moves.
@main
struct BoardWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "bacheca", provider: Provider()) { entry in
            SizedView(entry: entry)
        }
        .configurationDisplayName("Board")
        .description("Your late, due today and in progress tasks, and the ones you're waiting on from others.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct Entry: TimelineEntry {
    let date: Date
    let list: TodayList?
}

struct Provider: TimelineProvider {
    /// The list the app wrote, from the real home: inside the sandbox the home directory is the widget's container
    private func read() -> TodayList? {
        guard let home = getpwuid(getuid())?.pointee.pw_dir else { return nil }
        return TodayList.read(from: TodayList.file(home: URL(fileURLWithPath: String(cString: home))))
    }

    func placeholder(in context: Context) -> Entry {
        Entry(date: Date(), list: .example(on: Date()))
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: Date(), list: read() ?? .example(on: Date())))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let now = Date()
        let list = read()
        let calendar = Calendar.current
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        let entries = [Entry(date: now, list: list), Entry(date: midnight, list: list)]
        completion(Timeline(entries: entries, policy: .after(min(midnight, now.addingTimeInterval(15 * 60)))))
    }
}

struct SizedView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry

    var body: some View {
        BoardWidgetView(list: entry.list, date: entry.date, size: size)
            .containerBackground(.background, for: .widget)
            .widgetURL(URL(string: "notchscribe://bacheca"))
    }

    private var size: BoardWidgetSize {
        switch family {
        case .systemSmall: return .small
        case .systemLarge, .systemExtraLarge: return .large
        default: return .medium
        }
    }
}
