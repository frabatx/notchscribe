import ApplicationCore
import EngineCore
import SwiftUI

/// "Today" in the panel: the recorder's tasks that are late, due today or in progress, what they wait for from
/// others, and a field to add one on the fly. Everything else is on the board.
struct TodayView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let me = model.settings.recorderName
        let today = model.today
        let open = model.tasks.filter { !$0.isDone }
        let mine = open.filter { $0.isAssigned(to: me) && $0.status != BoardStatus.waiting }
        let urgent = mine.filter { ($0.due ?? "9999") <= today }.sorted { ($0.due ?? "", $0.number) < ($1.due ?? "", $1.number) }
        let doing = mine.filter { $0.status == BoardStatus.inProgress && !urgent.contains($0) }
        let waiting = open.filter { $0.status == BoardStatus.waiting || !$0.isAssigned(to: me) }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                let day = Date().formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "en_US")))
                Text(day.prefix(1).uppercased() + day.dropFirst())
                    .font(.headline)
                Spacer()
                Button { model.openBoard() } label: { Label("Board", systemImage: "rectangle.split.3x1") }
                    .help("All tasks, in columns (⌃⌥B)")
            }
            if model.tasks.isEmpty {
                Text("No tasks yet. Write one below: Claude asks you for whatever is missing.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if urgent.isEmpty && doing.isEmpty {
                Text("Nothing due today.").font(.callout).foregroundStyle(.secondary)
            }
            if !urgent.isEmpty { section("Late and due today", urgent.prefix(5)) }
            if !doing.isEmpty { section("In progress", doing.prefix(3)) }
            if !waiting.isEmpty {
                Text("Waiting on others: \(waiting.count)").font(.caption).foregroundStyle(.secondary).padding(.top, 2)
                ForEach(waiting.prefix(3)) { task in
                    row(task, who: task.assignees.first { !sameName($0, me) })
                }
            }
            if !model.boardProposals.isEmpty {
                Button { model.openBoard() } label: {
                    Label("Maybe already closed: \(model.boardProposals.count) · see them on the Board", systemImage: "checklist.checked")
                }
                .buttonStyle(.link).font(.callout)
                .help("The evening check found them done, no longer needed or doubled: you close them, with a click")
            }
            if let error = model.boardError {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
            }
            quickAdd
        }
        .onAppear { model.refreshTasks() }
    }

    private func section(_ title: String, _ tasks: ArraySlice<BoardTask>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            ForEach(tasks) { task in row(task, who: nil) }
        }
    }

    private func row(_ task: BoardTask, who: String?) -> some View {
        HStack(spacing: 6) {
            Button { model.move(task, to: TaskBoard.statuses.last!) } label: { Image(systemName: "circle") }
                .buttonStyle(.borderless).help("Done")
            Text(task.title).lineLimit(1)
            Spacer(minLength: 4)
            if let who { Text(who.split(separator: " ").first.map(String.init) ?? who).foregroundStyle(.secondary) }
            if let label = task.labels.first { Text(model.projectName(label)).foregroundStyle(.tertiary).lineLimit(1) }
            if let due = task.due { DueLabel(due: due, today: model.today, done: task.isDone) }
        }
        .font(.callout)
    }

    @ViewBuilder private var quickAdd: some View {
        Group {
            switch model.taskCheckState {
            case .idle: newTask
            case .checking(let text):
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("\(model.services.processing.assistant(for: model.settings.assistant).name) is checking “\(text)”…").lineLimit(1)
                    Spacer()
                    Button("Add now") { model.addQuickTaskNow(text) }.help("On the board as it is, with no questions")
                    Button("Cancel") { model.cancelTaskCheck() }
                }
                .font(.callout)
            case .asking(let check): answers(check)
            case .failed(let message, let text):
                VStack(alignment: .leading, spacing: 6) {
                    Label("Check failed: \(message)", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).lineLimit(2)
                    HStack {
                        Spacer()
                        Button("Cancel") { model.cancelTaskCheck() }
                        Button("Add as it is") { model.addQuickTaskNow(text) }.keyboardShortcut(.defaultAction)
                    }
                }
                .font(.callout)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }

    /// The field and its choices: Return asks Claude to look at it, ⚡︎ writes it as it is.
    private var newTask: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "plus.circle.fill").foregroundStyle(.secondary)
                TextField("New task…", text: $model.newTaskTitle)
                    .textFieldStyle(.plain)
                    .onSubmit { model.addQuickTask() }
                let empty = model.newTaskTitle.trimmingCharacters(in: .whitespaces).isEmpty
                Button("Add") { model.addQuickTask() }.disabled(empty)
                    .help("Claude checks it and asks you for whatever is missing")
                Button { model.addQuickTaskNow() } label: { Image(systemName: "bolt.fill") }.disabled(empty)
                    .help("Add now, with no questions")
            }
            HStack(spacing: 6) {
                Picker("For", selection: $model.newTaskPerson) {
                    Text("For me").tag("")
                    ForEach(model.taskPeople.dropFirst(), id: \.self) { Text($0).tag($0) }
                }
                Picker("Project", selection: $model.newTaskProject) {
                    Text("No project").tag("")
                    ForEach(model.projects.filter { !$0.tag.isEmpty }, id: \.tag) { Text($0.name).tag($0.tag) }
                }
                Picker("When", selection: $model.newTaskWhen) {
                    ForEach(AppModel.TaskWhen.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            .labelsHidden()
            .font(.caption)
        }
    }

    /// Claude's questions, each with its proposal, and the task as it would be accepting them: change what is wrong.
    private func answers(_ check: TaskCheck) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Claude asks, before adding it:").font(.caption).foregroundStyle(.secondary)
            ForEach(check.questions) { question in
                let suggestion = Text(question.proposal.isEmpty ? "" : "Suggested: \(question.proposal)")
                Text("• \(question.question) \(suggestion.foregroundColor(.secondary))")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField("Task", text: $model.pendingTask.title)
                .textFieldStyle(.roundedBorder)
                .onSubmit { model.confirmPendingTask() }
            HStack(spacing: 6) {
                Picker("For", selection: Binding(
                    get: { model.pendingTask.assignees.first ?? model.settings.recorderName },
                    set: { model.pendingTask.assignees = [$0] }
                )) {
                    ForEach(people, id: \.self) { Text(sameName($0, model.settings.recorderName) ? "For me" : $0).tag($0) }
                }
                Picker("Project", selection: Binding(
                    get: { model.pendingTask.labels.first ?? "" }, set: { model.pendingTask.labels = $0.isEmpty ? [] : [$0] }
                )) {
                    Text("No project").tag("")
                    ForEach(model.projects.filter { !$0.tag.isEmpty }, id: \.tag) { Text($0.name).tag($0.tag) }
                }
                Picker("When", selection: Binding(
                    get: { model.pendingTask.due ?? "" }, set: { model.pendingTask.due = $0.isEmpty ? nil : $0 }
                )) {
                    ForEach(dueChoices, id: \.date) { Text($0.label).tag($0.date) }
                }
            }
            .labelsHidden()
            .font(.caption)
            HStack {
                Spacer()
                Button("Cancel") { model.cancelTaskCheck() }
                Button("Add the task") { model.confirmPendingTask() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.pendingTask.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    /// The recorder, everyone known, and whoever Claude named.
    private var people: [String] {
        var names = model.taskPeople
        for name in model.pendingTask.assignees where !names.contains(where: { sameName($0, name) }) { names.append(name) }
        return names
    }

    /// The usual choices of date, plus Claude's when it is another one; one entry per date.
    private var dueChoices: [(label: String, date: String)] {
        var choices: [(label: String, date: String)] = [(AppModel.TaskWhen.none.rawValue, "")]
        for when in AppModel.TaskWhen.allCases where when != .none {
            if let date = when.due(), !choices.contains(where: { $0.date == date }) {
                choices.append(("\(when.rawValue) (\(shortDay(date) ?? date))", date))
            }
        }
        if let proposed = model.pendingTask.due, !choices.contains(where: { $0.date == proposed }) {
            choices.append(("On \(shortDay(proposed) ?? proposed)", proposed))
        }
        return choices
    }
}

/// "today", "11/12", red when late.
struct DueLabel: View {
    let due: String
    let today: String
    var done = false

    var body: some View {
        let late = !done && due < today
        Text(due == today ? "today" : shortDay(due) ?? due)
            .monospacedDigit()
            .foregroundStyle(late ? AnyShapeStyle(.red) : due == today ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            .help(late ? "Late" : "Due date")
    }
}
