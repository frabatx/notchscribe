import EngineCore
import EngineMac
import Foundation

/// "Notifications": what the app has to tell goes into one list (and the log) instead of lines over the panel.
extension AppModel {
    static var noticesURL: URL { notchscribeSupportFolder.appendingPathComponent("notifiche.json") }

    func notify(
        _ title: String, detail: String? = nil, folder: URL? = nil, action: Notice.Action? = nil, problem: Bool = true
    ) {
        let notice = Notice(title: title, detail: detail, folder: folder?.path, action: action, problem: problem)
        notices = NoticeList.adding(notice, to: notices)
        AppLog.write("notice: \(title)\(detail.map { " — \($0)" } ?? "")")
        saveNotices()
    }

    /// A message of the recorder or of a check, made of sentences: the first one is the title.
    func notify(message: String, folder: URL? = nil) {
        let parts = NoticeList.parts(of: message)
        notify(parts.title, detail: parts.detail, folder: folder)
    }

    var unreadNotices: Int { notices.filter { !$0.read }.count }
    var unreadProblem: Bool { notices.contains { !$0.read && $0.problem } }

    func markNoticesRead() {
        guard notices.contains(where: { !$0.read }) else { return }
        notices = notices.map { var notice = $0; notice.read = true; return notice }
        saveNotices()
    }

    /// A note that failed goes from the list together with its notice: the recording stays.
    func removeNotice(_ notice: Notice) {
        if notice.action == .retryNote || notice.action == .retryTranscript, let path = notice.folder {
            removeJob(URL(fileURLWithPath: path))
        }
        notices.removeAll { $0.id == notice.id }
        saveNotices()
    }

    func clearNotices() {
        for notice in notices { removeNotice(notice) }
    }

    /// The notice's button: writes the note again, transcribes again, shows the recording.
    func act(on notice: Notice) {
        guard let path = notice.folder, let action = notice.action else { return }
        let folder = URL(fileURLWithPath: path)
        switch action {
        case .retryNote:
            prepareNote(folder)
            notices.removeAll { $0.id == notice.id }
            saveNotices()
            showingNotices = false
        case .retryTranscript:
            enqueue(folder, .transcribe)
            notices.removeAll { $0.id == notice.id }
            saveNotices()
            showingNotices = false
        case .showRecording:
            reveal(folder)
        }
    }

    /// The call's sound stopped arriving during the recording, or it is back.
    func tell(_ change: CallAudioWatch.Change, folder: URL) {
        switch change {
        case .none: return
        case .stopped:
            let minutes = Int(CallAudioWatch.silence / 60)
            notify("No sound from the call for \(minutes) minutes",
                   detail: "The others' voices aren't being saved, only your microphone. If they are talking, choose "
                       + "Main screen as the source in Media: it takes all the Mac's sound. If it still doesn't come back, "
                       + "restart the Mac after the call.",
                   folder: folder, action: .showRecording)
            services.notifications.post(title: "No sound from the call", body: "Only your microphone is being saved", folder: folder)
            showingNotices = true
        case .back:
            notify("The call's sound is back", detail: "The others' voices are being saved again.", folder: folder,
                   problem: false)
        }
    }

    private func saveNotices() {
        guard !offline else { return }
        try? NoticeList.save(notices, to: Self.noticesURL)
    }
}
