import SwiftUI

/// The widget's three sizes.
public enum BoardWidgetSize: String, Sendable, CaseIterable {
    case small, medium, large
}

/// The board widget's face: drawn by the widget, and by the app with `--istantanea` to check its look.
/// Small: how many tasks are late, due today, in progress and waited for. Medium: the numbers and the first tasks.
/// Large: the tasks by section, today's first. A click anywhere opens the board (set by the widget).
public struct BoardWidgetView: View {
    let list: TodayList?
    let date: Date
    let size: BoardWidgetSize

    public init(list: TodayList?, date: Date, size: BoardWidgetSize) {
        self.list = list
        self.date = date
        self.size = size
    }

    public var body: some View {
        let today = TodayList.day(date)
        Group {
            if let list {
                let groups = list.groups(today: today)
                switch size {
                case .small: small(groups)
                case .medium: medium(groups, today: today)
                case .large: large(groups, today: today)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    header(short: size != .large)
                    Spacer(minLength: 0)
                    Text("Open notchscribe: the widget shows your tasks after the first launch.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Sizes

    private func small(_ groups: TodayList.Groups) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            header(short: true)
            Spacer(minLength: 2)
            counts(groups)
        }
    }

    private func medium(_ groups: TodayList.Groups, today: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                header(short: true)
                Spacer(minLength: 2)
                counts(groups)
            }
            .frame(width: 92, alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 5) {
                let shown = Array((groups.urgent + groups.doing).prefix(5))
                if shown.isEmpty {
                    nothing
                } else {
                    ForEach(shown) { row($0, today: today) }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// About ten rows fit: today's first, then a few in progress and waited for, the late ones in what is left.
    /// Each section says how many there are, also when not all of them fit.
    private func large(_ groups: TodayList.Groups, today: String) -> some View {
        let dueToday = groups.dueToday.prefix(4)
        let doing = groups.doing.prefix(3)
        let waiting = groups.waiting.prefix(2)
        let late = groups.late.prefix(max(2, 10 - dueToday.count - doing.count - waiting.count))
        return VStack(alignment: .leading, spacing: 9) {
            header(short: false)
            if groups.urgent.isEmpty && groups.doing.isEmpty { nothing }
            if !dueToday.isEmpty { section("Due today", groups.dueToday.count, dueToday, today: today) }
            if !late.isEmpty { section("Late", groups.late.count, late, today: today) }
            if !doing.isEmpty { section("In progress", groups.doing.count, doing, today: today) }
            if !waiting.isEmpty { section("Waiting on others", groups.waiting.count, waiting, today: today, person: true) }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Pieces

    @ViewBuilder private func header(short: Bool) -> some View {
        let english = Locale(identifier: "en_US")
        if short {
            HStack(alignment: .firstTextBaseline) {
                Text("Today").font(.headline)
                Spacer(minLength: 4)
                Text(date.formatted(.dateTime.weekday(.abbreviated).day().locale(english)))
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else {
            let day = date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(english))
            HStack(alignment: .firstTextBaseline) {
                Text(day.prefix(1).uppercased() + day.dropFirst()).font(.headline)
                Spacer(minLength: 4)
                Label("Board", systemImage: "rectangle.split.3x1").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func counts(_ groups: TodayList.Groups) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            count(groups.late.count, "late", .red)
            count(groups.dueToday.count, "due today", .orange)
            count(groups.doing.count, "in progress", .primary)
            count(groups.waiting.count, "waiting", .secondary)
        }
    }

    private func count(_ number: Int, _ label: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text("\(number)")
                .font(.title3.weight(.semibold)).monospacedDigit()
                .foregroundStyle(number == 0 ? Color.secondary : color)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var nothing: some View {
        Text("Nothing due today.").font(.callout).foregroundStyle(.secondary)
    }

    private func section(
        _ title: String, _ total: Int, _ items: ArraySlice<TodayList.Item>, today: String, person: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(title) · \(total)").font(.caption).foregroundStyle(.secondary)
            ForEach(items) { row($0, today: today, person: person) }
        }
    }

    private func row(_ item: TodayList.Item, today: String, person: Bool = false) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "circle").font(.caption2).foregroundStyle(.secondary)
            Text(item.title).lineLimit(1)
            Spacer(minLength: 4)
            if person, let who = item.person { Text(who).foregroundStyle(.secondary).fixedSize() }
            if let due = item.due { dueLabel(due, today: today).fixedSize() }
        }
        .font(.callout)
    }

    /// "today", "11/23", red when late: as on the board.
    private func dueLabel(_ due: String, today: String) -> some View {
        let parts = due.split(separator: "-")
        let year = String(today.prefix(4))
        let text = due == today ? "today"
            : parts.count == 3 ? (parts[0] == year ? "\(parts[1])/\(parts[2])" : "\(parts[1])/\(parts[2])/\(parts[0])") : due
        let color: Color = due < today ? .red : due == today ? .orange : .secondary
        return Text(text).monospacedDigit().foregroundStyle(color)
    }
}
