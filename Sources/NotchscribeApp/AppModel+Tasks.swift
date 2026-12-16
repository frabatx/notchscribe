import AppKit
import ApplicationCore
import EngineCore
import EngineMac

@MainActor
final class BoardActivity {
    fileprivate var boardWatch: DispatchSourceFileSystemObject?
    fileprivate var watchedBoard: String?
    fileprivate var boardSettle: Task<Void, Never>?
    fileprivate var taskCheckJob: Task<Void, Never>?
}

extension AppModel {
    enum TaskWhen: String, CaseIterable {
        case none = "No date", today = "Today", tomorrow = "Tomorrow", friday = "By Friday", nextWeek = "Next week"

        /// The due date it means, from `now`
        func due(from now: Date = Date()) -> String? {
            let calendar = Calendar.current
            let day: Date?
            switch self {
            case .none: return nil
            case .today: day = now
            case .tomorrow: day = calendar.date(byAdding: .day, value: 1, to: now)
            case .friday: day = calendar.nextDate(after: calendar.startOfDay(for: now).addingTimeInterval(-1),
                                                    matching: DateComponents(weekday: 6), matchingPolicy: .nextTime)
            case .nextWeek: day = calendar.date(byAdding: .day, value: 7, to: now)
            }
            return day.map { String(TaskBoard.stamp($0).prefix(10)) }
        }
    }

    var board: TaskBoard { TaskBoard(folder: settings.boardFolder) }
    var today: String { String(TaskBoard.stamp(Date()).prefix(10)) }

    /// Who tasks can be for: the recorder first, then the people of the map and of the voice library.
    var taskPeople: [String] {
        var names = [settings.recorderName]
        for name in projects.flatMap(\.people) + people.map(\.name) where !names.contains(where: { sameName($0, name) }) {
            names.append(name)
        }
        return [names[0]] + names.dropFirst().sorted()
    }

    func projectName(_ tag: String) -> String {
        projects.first { $0.tag == tag }?.name ?? tag
    }

    /// Reads the board and the map again (Claude or Backlog.md may have changed them).
    func refreshTasks() {
        let board = board
        let vault = URL(fileURLWithPath: settings.vaultFolder)
        Task.detached(priority: .utility) {
            let loaded = board.load()
            let map = ProjectMap.load(vault: vault)?.projects ?? []
            await MainActor.run { [weak self] in
                guard let self else { return }
                if self.tasks != loaded { self.tasks = loaded }
                if self.projects != map { self.projects = map }
                // A made-up board (the snapshots) never reaches the widget
                if !self.offline { WidgetFeedWriter.update(tasks: loaded, recorder: self.settings.recorderName) }
                if self.boardActivity.watchedBoard != board.tasksFolder.path { self.watchBoard() }
            }
        }
    }

    /// Reads the board again when its folder changes (a task written by Claude, by Backlog.md or by hand), so the
    /// widget is up to date even with the panel closed. Files are written whole, so a new name lands in the folder.
    private func watchBoard() {
        boardActivity.boardWatch?.cancel()
        boardActivity.boardWatch = nil
        let folder = board.tasksFolder.path
        boardActivity.watchedBoard = folder
        let descriptor = Darwin.open(folder, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor in self?.boardChanged() }
        }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.resume()
        boardActivity.boardWatch = source
    }

    /// Several files change together (a cleanup closes dozens): one read after they settle.
    private func boardChanged() {
        boardActivity.boardSettle?.cancel()
        boardActivity.boardSettle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.refreshTasks()
        }
    }

    /// Writes a new task on the board; false when it could not be written (the error is shown on the board).
    @discardableResult
    func addTask(_ task: BoardTask) -> Bool {
        defer { refreshTasks() }
        do {
            try board.prepare(labels: projects.map(\.tag).filter { !$0.isEmpty })
            let saved = try board.add(task)
            AppLog.write("task added: \(saved.id) \(saved.title)")
            boardError = nil
            return true
        } catch {
            boardError = "Can't write the task: \(error.localizedDescription)"
            return false
        }
    }

    /// "+ compito" from the panel, as written: for the chosen person (the recorder unless said), in the chosen project.
    func addQuickTaskNow(_ text: String? = nil) {
        let title = (text ?? newTaskTitle).trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        cancelTaskCheck(restoring: false)
        let person = newTaskPerson.isEmpty ? settings.recorderName : newTaskPerson
        addTask(BoardTask(
            title: title, status: column(for: person), assignees: [person],
            labels: newTaskProject.isEmpty ? [] : [newTaskProject], due: newTaskWhen.due()))
        resetQuickAdd()
    }

    /// "+ compito" through Claude: it completes what can be deduced (who, project, date) and asks about the rest,
    /// with a proposal for each answer; a task already clear goes straight on the board.
    func addQuickTask() {
        let text = newTaskTitle.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        let recorder = settings.recorderName
        let decided = TaskCheck.Decided(
            person: newTaskPerson.isEmpty ? nil : newTaskPerson, project: newTaskProject.isEmpty ? nil : newTaskProject,
            due: newTaskWhen.due())
        let prompt = TaskCheck.prompt(
            text: text, recorder: recorder, today: Date(), decided: decided, map: ProjectMap(projects: projects),
            people: Array(taskPeople.dropFirst()), language: settings.notesLanguage)
        taskCheckState = .checking(text)
        newTaskTitle = ""
        let assistant = settings.assistant
        boardActivity.taskCheckJob = Task { [weak self, secret = services.anthropic, processing = services.processing] in
            do {
                let answer = try await processing.ask(prompt, secret: secret, assistant: assistant)
                guard let self, self.taskCheckState == .checking(text) else { return }
                guard var check = TaskCheck.parse(answer, recorder: recorder) else {
                    self.taskCheckState = .failed("The answer can't be read", text: text)
                    return
                }
                // What was chosen in the panel wins over what Claude deduced
                if let person = decided.person { check.task.assignees = [person] }
                if let project = decided.project { check.task.labels = [project] }
                if let due = decided.due { check.task.due = due }
                check.task.status = self.column(for: check.task.assignees.first ?? recorder)
                AppLog.write("task checked by Claude: “\(text)” → \(check.complete ? "complete" : "\(check.questions.count) questions")")
                if check.complete {
                    self.addTask(check.task)
                    self.resetQuickAdd()
                } else {
                    self.pendingTask = check.task
                    self.taskCheckState = .asking(check)
                }
            } catch {
                guard let self, self.taskCheckState == .checking(text) else { return }
                self.taskCheckState = .failed(error.localizedDescription, text: text)
            }
        }
    }

    /// Answers given: the task, as edited, goes on the board.
    func confirmPendingTask() {
        var task = pendingTask
        task.title = task.title.trimmingCharacters(in: .whitespaces)
        guard !task.title.isEmpty else { return }
        task.status = column(for: task.assignees.first ?? settings.recorderName)
        addTask(task)
        resetQuickAdd()
    }

    /// Stops Claude's look; the text goes back in the field unless it was written anyway.
    func cancelTaskCheck(restoring: Bool = true) {
        boardActivity.taskCheckJob?.cancel()
        boardActivity.taskCheckJob = nil
        switch taskCheckState {
        case .checking(let text), .failed(_, let text): if restoring { newTaskTitle = text }
        case .asking: if restoring { newTaskTitle = pendingTask.title }
        case .idle: break
        }
        taskCheckState = .idle
    }

    private func resetQuickAdd() {
        boardActivity.taskCheckJob = nil
        taskCheckState = .idle
        newTaskTitle = ""
        newTaskWhen = .none
        newTaskPerson = ""
        newTaskProject = ""
    }

    /// Mine to do, or someone else's to wait for.
    private func column(for person: String) -> String {
        sameName(person, settings.recorderName) ? BoardStatus.todo : BoardStatus.waiting
    }

    func saveTask(_ task: BoardTask) {
        do {
            try board.save(task)
            boardError = nil
        } catch {
            boardError = "Can't save \(task.id): \(error.localizedDescription)"
        }
        refreshTasks()
    }

    func move(_ task: BoardTask, to status: String) {
        guard task.status != status else { return }
        var moved = task
        moved.status = status
        saveTask(moved)
        AppLog.write("task \(task.id) → \(status)")
    }

    func openBoard() {
        refreshTasks()
        BoardWindow.show(model: self)
    }
}
