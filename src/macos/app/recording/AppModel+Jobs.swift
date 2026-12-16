import AppKit
import ApplicationCore
import EngineCore

extension AppModel: RecordingWorkspace {
    func enqueue(_ folder: URL, _ kind: RecordingJob.Kind) {
        jobWorker.enqueue(folder, kind, in: self)
    }

    func skipNote(_ folder: URL) {
        jobWorker.skipNote(folder, in: self)
    }

    func removeJob(_ folder: URL) {
        if jobs.job(for: folder)?.failure != nil { jobs.remove(folder) }
    }

    func transcriptReady(in folder: URL, lines: [TranscriptLine]) {
        if let shownFolder, MeetingPackage.sameFolder(shownFolder, folder) { transcript = lines }
        refreshVoiceGroups(including: shownFolder ?? folder)
    }

    func draftReady(in folder: URL) {
        if phase == .idle { openDraft(folder) }
    }

    func jobFailed(_ job: RecordingJob, title: String, message: String) {
        notify("\(title) failed · \(job.title)", detail: message, folder: job.folder,
               action: job.kind == .transcribe ? .retryTranscript : .retryNote)
    }

    /// Transcribes again a recording chosen by hand (e.g. one whose processing failed), then drafts its note.
    func chooseRecordingToProcess() {
        guard !isBusy else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = URL(fileURLWithPath: settings.recordingsFolder)
        panel.message = "Choose the folder of a notchscribe recording"
        panel.prompt = "Reprocess"
        NSApp.activate()
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        guard MeetingPackage.isPackage(folder) else {
            phase = .failed("\(folder.lastPathComponent) isn't a notchscribe recording (meeting.json is missing)", folder: nil)
            return
        }
        enqueue(folder, .transcribe)
    }
}
