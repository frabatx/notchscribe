import EngineCore
import SwiftUI

/// "Notifications", from the bell at the bottom of the panel: everything the app had to tell, newest first, in one
/// place (a problem during a recording, a note that failed, a check that didn't run). A blue dot on what is new.
struct NoticesView: View {
    @ObservedObject var model: AppModel
    /// What was new when the section opened: everything is marked as read, the dots stay until it closes
    @State private var newAtOpen: Set<UUID> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Notifications").font(.headline)
                Spacer()
                if !model.notices.isEmpty {
                    Button("Clear all") { model.clearNotices() }
                        .buttonStyle(.link)
                        .help("Empties the list (the recordings stay)")
                }
                Button("Done") { model.showingNotices = false }
            }
            if model.notices.isEmpty {
                Text("Nothing to report. A problem during a recording, a note that failed or a check that didn't run shows up here.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(model.notices) { notice in
                            row(notice)
                            if notice.id != model.notices.last?.id { Divider() }
                        }
                    }
                }
                .frame(maxHeight: 380)
            }
        }
        .onAppear {
            newAtOpen = Set(model.notices.filter { !$0.read }.map(\.id))
            model.markNoticesRead()
        }
    }

    private func row(_ notice: Notice) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(newAtOpen.contains(notice.id) ? Color.accentColor : .clear)
                .frame(width: 6, height: 6)
                .padding(.top, 6)
            Image(systemName: notice.problem ? "exclamationmark.circle" : "checkmark.circle")
                .foregroundStyle(notice.problem ? Color.red : .green)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(notice.title).font(.callout.weight(.medium)).lineLimit(2)
                    if notice.count > 1 {
                        Text("×\(notice.count)").font(.caption).foregroundStyle(.secondary)
                            .help("Happened \(notice.count) times")
                    }
                }
                if let detail = notice.detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(3).help(detail)
                }
                HStack(spacing: 10) {
                    Text(Self.when(notice.date)).font(.caption2).foregroundStyle(.tertiary)
                    if let action = notice.action {
                        Button(Self.label(action)) { model.act(on: notice) }
                            .buttonStyle(.link).font(.caption)
                            .disabled(action != .showRecording && model.isBusy)
                    }
                }
            }
            Spacer(minLength: 4)
            Button { model.removeNotice(notice) } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless).foregroundStyle(.secondary)
                .help("Remove (the recording stays)")
        }
        .padding(.vertical, 7)
    }

    private static func label(_ action: Notice.Action) -> String {
        switch action {
        case .retryNote: "Write the note again"
        case .retryTranscript: "Transcribe again"
        case .showRecording: "Show the recording"
        }
    }

    /// 14:32 today, "Yesterday 14:32", "12/10 14:32" before.
    static func when(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        let time = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday \(time)"
        }
        let day = calendar.dateComponents([.month, .day], from: date)
        return "\(day.month ?? 0)/\(day.day ?? 0) \(time)"
    }
}
