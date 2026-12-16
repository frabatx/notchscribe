import ApplicationCore
import EngineCore
import EngineMac
import Foundation

extension AppModel {
    func loadPendingDrafts() {
        drafts = PendingDraft.load(in: URL(fileURLWithPath: settings.recordingsFolder), notes: settings.notesFolder)
    }

    func pendingDraft(for folder: URL) -> PendingDraft? {
        drafts.first { MeetingPackage.sameFolder($0.folder, folder) }
    }

    func removePendingDraft(in folder: URL) {
        drafts.removeAll { MeetingPackage.sameFolder($0.folder, folder) }
    }

    /// Opens a draft waiting to be looked at, with its transcript, its points and its voices without a name.
    @discardableResult
    func openDraft(_ folder: URL) -> Bool {
        guard !isBusy, let pending = pendingDraft(for: folder) else { return false }
        loadTranscriptAndPoints(folder)
        tasksFromCall = 0
        tasksClosedByCall = 0
        refreshTasks()
        phase = .review(pending.draft, folder: folder)
        refreshDraftFolders()
        refreshVoiceGroups(including: folder)
        return true
    }

    /// A notification clicked: its draft if it is waiting, otherwise the recording.
    func openRecording(_ folder: URL) {
        if !isBusy, !openDraft(folder) { showRecording(folder) }
    }

    /// Shows a recording already transcribed, e.g. to name its voices: its transcript and its voices without a name.
    func showRecording(_ folder: URL) {
        // Never over a recording in progress or a draft waiting for approval
        if case .review = phase { return }
        guard !isBusy, MeetingPackage.isPackage(folder) else { return }
        loadTranscriptAndPoints(folder)
        refreshVoiceGroups(including: folder)
        phase = .done(note: nil, folder: folder)
    }

    private func loadTranscriptAndPoints(_ folder: URL) {
        transcript = TranscriptLine.load(from: MeetingPackage(folder: folder))
        notePoints = NotePoints(loading: folder)
    }

    func savePoints(for folder: URL) {
        do {
            try notePoints.save(for: folder)
        } catch {
            notify("Couldn't save the points for the note", detail: error.localizedDescription, folder: folder)
        }
    }

    /// "Prepare the note" / "Redo the draft": the points as they are now go with it.
    func prepareNote(_ folder: URL) {
        savePoints(for: folder)
        enqueue(folder, .draft)
    }

    /// "Redo the draft": the note is written again in the background, with the points as they are now. The draft
    /// stays in "To approve" until the new one replaces it.
    func redraft() {
        guard case .review(_, let folder) = phase, !savingNote else { return }
        AppLog.write("draft to redo with the points: \(folder.lastPathComponent)")
        prepareNote(folder)
        phase = .idle
    }

    /// Keeps or drops a task Claude proposed from the call.
    func toggleProposedTask(_ id: UUID) {
        guard case .review(var draft, let folder) = phase, let index = draft.tasks.firstIndex(where: { $0.id == id }) else { return }
        draft.tasks[index].keep.toggle()
        phase = .review(draft, folder: folder)
    }

    /// Ticks or unticks an open task the call shows done: ticked, it is closed when the note is saved.
    func toggleProposedClose(_ id: String) {
        guard case .review(var draft, let folder) = phase, let index = draft.closes.firstIndex(where: { $0.id == id }) else { return }
        draft.closes[index].close.toggle()
        phase = .review(draft, folder: folder)
    }

    /// The open tasks the call closes, among those the user ticked: done, with the call and why in the description.
    private func closeTasks(_ proposed: [NoteDraft.ProposedClose], note: URL, name: String) -> Int {
        var closed = 0
        for close in proposed where close.close {
            guard var task = board.load().first(where: { $0.id == close.id }), !task.isDone else { continue }
            let language = settings.notesLanguage
            task.close(reason: callCloseReason(note: name, why: close.why, language: language), language: language)
            let reference = noteLink(note).absoluteString
            if !task.references.contains(reference) { task.references.append(reference) }
            do {
                try board.save(task)
                AppLog.write("task closed by the call: \(task.id) \(task.title)")
                closed += 1
            } catch {
                boardError = "Can't close \(task.id): \(error.localizedDescription)"
            }
        }
        if closed > 0 { refreshTasks() }
        return closed
    }

    func reviewingDraft(in folder: URL) -> Bool {
        guard case .review(_, let current) = phase else { return false }
        return MeetingPackage.sameFolder(current, folder)
    }

    func saveDraft() {
        guard case .review(var draft, let folder) = phase, !savingNote else { return }
        // The text as it is in the file: "Open draft" lets the user change it in another editor. Emptied or deleted
        // there, nothing is saved (not the copy in memory either, to Notion or to a file)
        do {
            draft = try draft.reloadingMarkdown()
        } catch {
            warningForDraft = error.localizedDescription
            AppLog.write("note not saved (\(folder.lastPathComponent)): \(error.localizedDescription)")
            return
        }
        warningForDraft = nil
        phase = .review(draft, folder: folder)
        if settings.destination == .notion {
            saveDraftToNotion(draft, folder: folder)
            return
        }
        do {
            let saved = try draft.saveLocally(in: MeetingPackage(folder: folder), settings: settings, projectMap: projectMap)
            finishSaving(draft, folder: folder, note: saved.note, transcript: saved.transcript,
                         created: saved.created, createdFolders: saved.createdFolders)
        } catch {
            phase = .failed("Can't save the note: \(error.localizedDescription)", folder: folder)
        }
    }

    /// After the note is saved (a file, or a page of a service): the answer kept, the meeting's folder remembered,
    /// the tasks on the board.
    func finishSaving(
        _ draft: NoteDraft, folder: URL, note: URL, transcript: URL?, created: [URL] = [], createdFolders: [URL] = [],
        createdPages: [String] = []
    ) {
        // Notion may complete while another call is recording or another draft is open.
        // Finish the saved note's bookkeeping without replacing that call's controls.
        let package = MeetingPackage(folder: folder)
        let reviewing = reviewingDraft(in: folder)
        NoteDraft.decide(in: package, savedAs: note)
        let info = try? package.readInfo()
        // The guide's example: what it made is written down (to take it away), its tasks stay off the board
        if info?.example == true {
            let files = note.isFileURL ? [note] + (transcript.map { [$0] } ?? []) + created : []
            ExampleCall.record(.init(
                files: files.map(\.path), folders: createdFolders.map(\.path),
                notionPage: note.isFileURL ? nil : note.absoluteString, notionCreated: createdPages), in: folder)
            change { $0.exampleDone = true }
            removePendingDraft(in: folder)
            tasksFromCall = 0
            tasksClosedByCall = 0
            if reviewing { phase = .done(note: note, folder: folder) }
            AppLog.write("example note saved: \(note.isFileURL ? note.path : note.absoluteString)")
            return
        }
        if let info { rememberFolder(draft.folder, for: info, in: folder) }
        if let transcript { AppLog.write("transcript saved: \(transcript.path)") }
        removePendingDraft(in: folder)
        let additions = draft.tasksToAdd(afterSaving: note, settings: settings, existing: tasks)
        tasksFromCall = 0
        for task in additions {
            if addTask(task) { tasksFromCall += 1 }
        }
        // The note's name, also when it is a Notion page
        // Only if the board is still the one the proposals were made for
        let closes = draft.closes(onBoard: boardCheckFolder)
        if closes.count < draft.closes.count {
            AppLog.write("tasks to close not closed: they were proposed for another board (\(draft.board ?? "?"))")
        }
        tasksClosedByCall = closeTasks(closes, note: note, name: (draft.fileName as NSString).deletingPathExtension)
        if reviewing { phase = .done(note: note, folder: folder) }
        let shown = note.isFileURL ? note.path : note.absoluteString
        AppLog.write("note saved: \(shown)\(tasksFromCall > 0 ? ", \(tasksFromCall) tasks on the board" : "")"
            + (tasksClosedByCall > 0 ? ", \(tasksClosedByCall) closed" : ""))
    }

    func discardDraft() {
        guard case .review(_, let folder) = phase, !savingNote else { return }
        NoteDraft.decide(in: MeetingPackage(folder: folder), savedAs: nil)
        removePendingDraft(in: folder)
        phase = .done(note: nil, folder: folder)
        AppLog.write("draft discarded: \(folder.path)")
    }
}
