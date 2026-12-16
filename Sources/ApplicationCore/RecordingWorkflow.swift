import EngineCore
import Foundation

/// The host owns the observable state. Only these callbacks depend on what the user is looking at.
@MainActor
package protocol RecordingWorkspace: AnyObject {
    var jobs: RecordingJobs { get set }
    var drafts: [PendingDraft] { get set }
    var settings: Settings { get }
    var isRecording: Bool { get }
    func noteContext(for package: MeetingPackage, info: MeetingInfo) -> Processing.NoteContext
    func transcriptReady(in folder: URL, lines: [TranscriptLine])
    func draftReady(in folder: URL)
    func jobFailed(_ job: RecordingJob, title: String, message: String)
}

/// One worker per workspace. A cancelled tool must return before its successor can
/// touch the same recording. Jobs are identified by request ID, even on a retry.
@MainActor
package final class RecordingWorkflow {
    private let processing: Processing
    private let secret: any SecretStore
    private let notifications: any NotificationService
    private var running: (folder: URL, task: Task<Void, Never>)?

    package init(processing: Processing, secret: any SecretStore, notifications: any NotificationService) {
        self.processing = processing
        self.secret = secret
        self.notifications = notifications
    }

    package func enqueue(_ folder: URL, _ kind: RecordingJob.Kind, in workspace: any RecordingWorkspace) {
        guard workspace.jobs.enqueue(folder, kind) else { return }
        processing.log("queued (\(kind == .transcribe ? "transcript" : "draft")): \(folder.lastPathComponent)")
        startNext(in: workspace)
    }

    private func startNext(in workspace: any RecordingWorkspace) {
        guard running == nil, let job = workspace.jobs.next else { return }
        let task = Task { [weak workspace] in
            guard let workspace else { running = nil; return }
            if !Task.isCancelled { await run(job, in: workspace) }
            running = nil
            startNext(in: workspace)
        }
        running = (job.folder, task)
    }

    package func skipNote(_ folder: URL, in workspace: any RecordingWorkspace) {
        guard let kind = workspace.jobs.skipNote(folder) else { return }
        if kind == .transcribe {
            processing.log("no note after the transcript: \(folder.lastPathComponent)")
            return
        }
        if let running, MeetingPackage.sameFolder(running.folder, folder) { running.task.cancel() }
        // A stopped draft must not reappear after restart. A previous version under review stays available.
        if !workspace.drafts.contains(where: { MeetingPackage.sameFolder($0.folder, folder) }) {
            NoteDraft.decide(in: MeetingPackage(folder: folder), savedAs: nil)
        }
        processing.log("note stopped: \(folder.path)")
    }

    private func run(_ job: RecordingJob, in workspace: any RecordingWorkspace) async {
        let package = MeetingPackage(folder: job.folder)
        do {
            let info = try package.readInfo()
            switch job.kind {
            case .transcribe:
                workspace.jobs.progress(job, "Transcribing…")
                try await processing.runEngine(package, priority: workspace.isRecording ? .utility : .normal) { line in
                    Task { @MainActor in workspace.jobs.progress(job, line) }
                }
                // Read the current choice after the await. The user can skip the note during transcription.
                let wantsNote = workspace.settings.writesNote(for: info)
                let requested = workspace.jobs.job(for: job.folder)?.note == true
                let result = workspace.jobs.finishTranscript(job, wantsNote: wantsNote)
                guard result != .ignored else { return }
                let lines = TranscriptLine.load(from: package)
                workspace.transcriptReady(in: job.folder, lines: lines)
                processing.log("transcript ready: \(job.folder.path), \(lines.count) paragraphs")
                if result == .complete {
                    if requested && !wantsNote {
                        processing.log("no note after the transcript: the preset \(info.preset) is transcript only, or it can't be told")
                    }
                    notifications.post(title: "Transcript ready", body: job.title, folder: job.folder)
                }
            case .draft:
                let settings = workspace.settings
                let assistant = processing.assistant(for: settings.assistant).name
                workspace.jobs.progress(job, "\(assistant) is writing the note…")
                // The setup trial must not load a real map, task board, folder history or Notion projects.
                let context = info.example == true
                    ? Processing.NoteContext(notes: package.folder, inbox: "", attachments: "", projects: [],
                                             recent: [], tree: [], destination: settings.destination,
                                             language: settings.notesLanguage)
                    : workspace.noteContext(for: package, info: info)
                processing.log("note of \(job.folder.lastPathComponent): project according to the app \(context.guess?.name ?? "none")")
                let draft = try await processing.draftNote(
                    package, info: info, context: context, assistant: settings.assistant,
                    secret: secret, notifications: notifications, model: settings.noteModelName)
                guard workspace.jobs.finishDraft(job) else { return }
                processing.log("folder chosen by \(processing.assistant(for: settings.assistant).name): \(draft.folder)"
                    + (draft.alternatives.isEmpty ? "" : " (or \(draft.alternatives.map(\.folder).joined(separator: ", ")))"))
                let pending = PendingDraft(folder: job.folder, draft: draft, date: Date())
                NoteDraft.forgetDecision(in: package)
                workspace.drafts.removeAll { MeetingPackage.sameFolder($0.folder, job.folder) }
                workspace.drafts.insert(pending, at: 0)
                processing.log("draft ready: \(draft.target)")
                notifications.post(title: "Note ready to review", body: pending.title, folder: job.folder)
                workspace.draftReady(in: job.folder)
            }
        } catch {
            guard workspace.jobs.fail(job, message: error.localizedDescription) else { return }
            let title = job.kind == .transcribe ? "Transcript" : "Note"
            processing.log("\(title.lowercased()) failed (\(job.folder.path)): \(error.localizedDescription)")
            notifications.post(title: "\(title) failed", body: "\(job.title): \(error.localizedDescription)", folder: job.folder)
            workspace.jobFailed(job, title: title, message: error.localizedDescription)
        }
    }
}
