import AppKit
import ApplicationCore
import EngineCore
import EngineMac
import Foundation

/// The evening check of the board (BoardCheck in the engine). From 19:00, or at the first chance after a day missed,
/// the assistant reads the open tasks and what happened since the last check (`evidence.py` of the skill tasks: calls
/// and documents, work with Claude Code and Codex, commits) and says which tasks look done, no longer needed or
/// doubled. Nothing is closed by it: the proposals wait on the board for “Close” or “No”. The first check is the
/// evening after the first launch; a board with nothing open is not sent to the assistant.
extension AppModel {
    static let boardCheckHour = 19
    static var boardCheckURL: URL { notchscribeSupportFolder.appendingPathComponent(BoardCheck.fileName) }

    /// Only in the app itself (not in the snapshots): a look every 5 minutes, the first a minute after launch.
    /// The starting point is recorded at once, whatever the setting: neither the evening check nor “Check now” (even
    /// in the first minute) ever looks at what happened before the first launch.
    func startBoardChecks() {
        if boardCheck.start(at: Date()) {
            saveBoardCheck()
            AppLog.write("board check: starting point recorded, the first one in the evening from \(Self.boardCheckHour):00")
        }
        boardCheckTimer?.invalidate()
        boardCheckTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkBoardIfDue() }
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            self?.checkBoardIfDue()
        }
    }

    /// The board's folder as the check keeps it with its proposals (and a draft with the tasks it may close)
    var boardCheckFolder: String { board.folder.standardizedFileURL.path }

    /// The check runs when it is due, if it is on in the settings and nothing is being recorded or closed.
    func checkBoardIfDue(now: Date = Date()) {
        guard settings.checksBoard, !offline else { return }
        // The first time (normally at launch already): the checks start now, the first one is this evening (or
        // tomorrow's, after 19:00)
        if boardCheck.start(at: now) {
            saveBoardCheck()
            AppLog.write("board check: first one in the evening, from \(Self.boardCheckHour):00")
            return
        }
        guard !boardChecking, !isBusy, SkillPackage.plugin != nil,
              BoardCheck.isDue(
                  now: now, lastRun: boardCheck.startingPoint, lastAttempt: boardCheck.lastAttempt, hour: Self.boardCheckHour)
        else { return }
        checkBoardNow()
    }

    /// A one-off check never opts the user into the scheduled one.
    func requestBoardCheck() {
        if !settings.checksBoard {
            let alert = NSAlert()
            alert.messageText = "Check your open tasks once?"
            alert.informativeText = "Your assistant will compare open tasks with up to a week of notes, documents, "
                + "Claude Code and Codex session content, and Git commits. Automatic checks will stay off."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Check once")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        checkBoardNow()
    }

    private func checkBoardNow() {
        guard !boardChecking else { return }
        boardChecking = true
        let now = Date()
        let from = BoardCheck.since(now: now, lastRun: boardCheck.startingPoint)
        let to = BoardCheck.day(now)
        let board = board
        let folder = boardCheckFolder
        let person = settings.recorderName
        let assistant = settings.assistant
        let language = settings.notesLanguage
        Task { [weak self, secret = services.anthropic, processing = services.processing] in
            do {
                let result = try await processing.reviewBoard(
                    board, from: from, to: to, person: person, language: language, secret: secret, assistant: assistant)
                self?.boardCheckDone(result.proposals, open: result.tasks, at: now, board: folder)
            } catch {
                self?.boardCheckFailed(error, at: now)
            }
        }
    }

    private func boardCheckDone(_ proposals: [BoardCheck.Proposal], open: [BoardTask], at date: Date, board folder: String) {
        boardCheck.finished(proposals, open: open, at: date, board: folder)
        saveBoardCheck()
        boardChecking = false
        AppLog.write("board check: \(proposals.count) proposals (\(proposals.map(\.id).joined(separator: ", ")))")
    }

    /// A check that did not finish (the evidence incomplete, the assistant not answering) does not count as done:
    /// the next one looks again from the last finished one, so no day is skipped. It is tried again a couple of hours
    /// later, so a Claude that does not answer is not asked again every 5 minutes.
    private func boardCheckFailed(_ error: Error, at date: Date) {
        boardCheck.failed(error.localizedDescription, at: date)
        saveBoardCheck()
        boardChecking = false
        AppLog.write("board check failed: \(error.localizedDescription)")
        notify("The evening check of the board didn't run", detail: error.localizedDescription)
    }

    /// “Close”: the task goes to Done with the check's reason at the end of its description.
    func closeProposed(_ id: String) {
        // Proposals made for another board folder are not about these tasks
        boardCheck.use(board: boardCheckFolder)
        guard let proposal = boardCheck.proposals.first(where: { $0.id == id }) else {
            saveBoardCheck()
            return
        }
        if var task = board.load().first(where: { $0.id == id }), !task.isDone {
            task.close(reason: proposal.why, language: settings.notesLanguage)
            do {
                try board.save(task)
                AppLog.write("task closed by the board check: \(id) \(task.title)")
            } catch {
                boardError = "Can't close \(id): \(error.localizedDescription)"
                return
            }
        }
        boardCheck.closed(id)
        saveBoardCheck()
        refreshTasks()
    }

    /// “No”: the task stays as it is and is not proposed again.
    func dismissProposed(_ id: String) {
        boardCheck.use(board: boardCheckFolder)
        boardCheck.dismiss(id)
        saveBoardCheck()
        AppLog.write("board check proposal dismissed: \(id)")
    }

    /// The proposals whose task is still open, with the task; none when they were made for another board folder.
    var boardProposals: [(proposal: BoardCheck.Proposal, task: BoardTask)] {
        boardCheck.isAbout(board: boardCheckFolder) ? boardCheck.pending(tasks) : []
    }

    private func saveBoardCheck() {
        guard !offline else { return }
        do {
            try boardCheck.save(to: Self.boardCheckURL)
        } catch {
            AppLog.write("board check: can't save it (\(error.localizedDescription))")
        }
    }
}
