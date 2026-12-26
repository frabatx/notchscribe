import AppKit
import ApplicationCore
import EngineCore
import EngineMac

/// Desktop owns only its own meeting packages. It never uses the main app's
/// recording index, pending approvals, task board or note destination.
@MainActor private final class DesktopReview: RecordingWorkspace, NotificationService {
    static let shared = DesktopReview()
    var callback: Callback?
    var jobs = RecordingJobs()
    var drafts: [PendingDraft] = []
    private var active: CurrentRecording? {
        CurrentRecording.load(from: DesktopMeetings.root.appendingPathComponent(".current.json"))
    }
    var isRecording: Bool { active != nil }
    let settings: Settings
    private let command: ClaudeCommand
    private let provider: String
    private lazy var worker = RecordingWorkflow(
        processing: Processing(tools: MacTools(pinnedCommand: command), log: { _ in }),
        secret: KeychainSecret(service: "it.frabatx.notchscribe.anthropic", account: "api-key",
                               label: "notchscribe — Anthropic API key"),
        notifications: self, mode: .review)

    private init() {
        let launcher = MacTools().claudeCommand
        command = launcher
        var preferences = Settings.defaults
        if let data = try? Data(contentsOf: UserFolders.current.settings),
           let values = try? JSONDecoder().decode(Settings.self, from: data) {
            preferences.assistant = values.assistant
            preferences.noteModel = values.noteModel
        }
        preferences.noteLanguage = NoteLanguage.load().rawValue
        let chosen = launcher.usesProfile ? Assistant.claude :
            (preferences.assistant.flatMap(Assistant.init(rawValue:)) ?? .claude)
        preferences.assistant = chosen.rawValue
        settings = preferences
        provider = chosen == .claude ? launcher.title : chosen.name
    }

    private func send(_ state: String, _ folder: URL, _ message: String = "") {
        let event = ["state": state, "folder": folder.path, "message": message]
        guard let data = try? JSONEncoder().encode(event) else { return }
        data.withUnsafeBytes { callback?(0, 0, $0.baseAddress, Int32($0.count)) }
    }

    private func valid(_ folder: URL) -> Bool {
        guard folder.deletingLastPathComponent().standardizedFileURL.path == DesktopMeetings.root.standardizedFileURL.path,
              (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
              active?.folder != folder.path, MeetingPackage.isPackage(folder) else { return false }
        let files = ["meeting.json", "engine.json", "mic.m4a", "call.m4a", "frames", "frames.jsonl", "transcript.md",
                     "punti.md", "markers.jsonl", "nota-bozza.md", "nota-bozza.json", "note.md"]
        return !files.contains { file in
            (try? FileManager.default.destinationOfSymbolicLink(atPath: folder.appendingPathComponent(file).path)) != nil
        }
    }

    func handle(_ action: String, path: String, text: String) {
        if action == "list" {
            let folders = (try? FileManager.default.contentsOfDirectory(at: DesktopMeetings.root,
                includingPropertiesForKeys: [.isSymbolicLinkKey], options: .skipsHiddenFiles)) ?? []
            send("provider", DesktopMeetings.root, provider)
            for url in folders.sorted(by: { $0.path > $1.path }).lazy.filter({ self.valid($0) }).prefix(30) {
                send("meeting", url)
            }
            return
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        guard valid(folder) else { return send("missing", folder, "This recording is unavailable.") }
        if action == "reveal" { NSWorkspace.shared.open(folder); return }
        let package = MeetingPackage(folder: folder)
        let transcript = folder.appendingPathComponent("transcript.md")
        let approved = folder.appendingPathComponent("note.md")
        let files = FileManager.default
        if let job = jobs.job(for: folder), job.failure == nil {
            return send(job.kind == .draft ? "writing" : "transcribing", folder)
        }
        if files.fileExists(atPath: approved.path) {
            if action == "approve" {
                return send("saveFailed", folder, "A note.md already exists. Your edits are still here.")
            }
            guard let note = try? String(contentsOf: approved, encoding: .utf8) else {
                return send("missing", folder, "Could not read the saved note.")
            }
            return send("approved", folder, note)
        }
        if action == "approve" {
            do {
                try NoteDraft.approveReview(in: package, markdown: text)
                send("approved", folder, text)
            } catch { send("saveFailed", folder, "Could not create note.md. Your edits are still here.") }
        } else if let draft = NoteDraft.load(from: package) {
            send("draft", folder, draft.markdown)
        } else if ["nota-bozza.md", "nota-bozza.json"].contains(where: {
            files.fileExists(atPath: folder.appendingPathComponent($0).path)
        }) {
            send("missing", folder, "An incomplete draft already exists. Check the recording folder.")
        } else if !files.fileExists(atPath: transcript.path) {
            guard action == "transcribe" else { return send("waiting", folder) }
            guard MacTools().bundledEngineFolder != nil else {
                return send("transcriptFailed", folder, "The transcription engine is missing. Rebuild the desktop app.")
            }
            send("transcribing", folder)
            worker.enqueue(folder, .transcribe, in: self)
        } else if action == "draft" {
            guard !CommandLine.arguments.contains("--test-record") else {
                return send("draftFailed", folder, "Assistant disabled in capture tests.")
            }
            guard !command.usesProfile || command.executable != nil else {
                return send("draftFailed", folder, "Check the configured assistant profile and restart the preview.")
            }
            send("writing", folder)
            worker.enqueue(folder, .draft, in: self)
        } else {
            transcriptReady(in: folder, lines: TranscriptLine.reviewLines(from: package))
        }
    }

    func transcriptReady(in folder: URL, lines: [TranscriptLine]) {
        send(lines.isEmpty ? "empty" : "ready", folder)
    }

    func draftReady(in folder: URL) {
        handle("load", path: folder.path, text: "")
    }

    func jobFailed(_ job: RecordingJob, title: String, message: String) {
        if job.kind == .draft {
            send("draftFailed", job.folder, "Check the assistant, its sign-in and connection, then try again.")
        } else {
            send("transcriptFailed", job.folder, "Check the audio and model download, then retry.")
        }
    }

    func noteContext(for package: MeetingPackage, info: MeetingInfo) -> Processing.NoteContext {
        .local(package, settings: settings)
    }

    // Completion is presented inline even when the panel has been hidden.
    func setUp(onOpen: @escaping (URL) -> Void) {}
    func post(title: String, body: String, folder: URL) {}
}

@_cdecl("studio_review")
@MainActor public func studioReview(
    _ callback: @escaping @convention(c) (Int32, Int32, UnsafeRawPointer?, Int32) -> Void,
    _ action: UnsafePointer<CChar>, _ path: UnsafePointer<CChar>, _ text: UnsafePointer<CChar>
) {
    let review = DesktopReview.shared
    review.callback = callback
    review.handle(String(cString: action), path: String(cString: path), text: String(cString: text))
}
