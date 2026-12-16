import AppKit
import ApplicationCore
import EngineCore
import SwiftUI

/// The board's own window: it needs more room than the panel under the icon.
@MainActor
enum BoardWindow {
    private static var window: NSWindow?

    static func show(model: AppModel) {
        if window == nil {
            let created = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1160, height: 680),
                styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            created.title = "Task board"
            created.isReleasedWhenClosed = false
            created.contentView = NSHostingView(rootView: BoardView(model: model))
            created.setFrameAutosaveName("Bacheca")
            if created.frame.origin == .zero { created.center() }
            window = created
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

/// The four columns, filtered by project and person; cards move by dragging, a click opens them.
struct BoardView: View {
    @ObservedObject var model: AppModel
    @State private var project = ""
    @State private var person = ""
    @State private var editing: BoardTask?
    @State private var dropTarget: String?
    private let refresh = Timer.publish(every: 20, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Picker("Project", selection: $project) {
                    Text("All projects").tag("")
                    ForEach(model.projects.filter { !$0.tag.isEmpty }, id: \.tag) { Text($0.name).tag($0.tag) }
                }
                .frame(maxWidth: 260)
                Picker("Person", selection: $person) {
                    Text("Everyone").tag("")
                    Text("Mine").tag(model.settings.recorderName)
                    ForEach(model.taskPeople.dropFirst(), id: \.self) { Text($0).tag($0) }
                }
                .frame(maxWidth: 260)
                Spacer()
                Button { editing = BoardTask(title: "", assignees: [model.settings.recorderName], labels: project.isEmpty ? [] : [project]) } label: {
                    Label("New task", systemImage: "plus")
                }
                Button { NSWorkspace.shared.open(model.settings.boardFolder) } label: { Image(systemName: "folder") }
                    .help("The task files (Backlog.md format)")
            }
            if let error = model.boardError {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            BoardCheckBox(model: model)
            HStack(alignment: .top, spacing: 12) {
                ForEach(TaskBoard.statuses, id: \.self) { column($0) }
            }
        }
        .padding(16)
        .frame(minWidth: 900, minHeight: 480)
        .onAppear { model.refreshTasks() }
        .onReceive(refresh) { _ in model.refreshTasks() }
        .sheet(item: $editing) { task in
            TaskEditor(model: model, task: task) { editing = nil }
        }
    }

    private var shown: [BoardTask] {
        model.tasks.filter { task in
            (project.isEmpty || task.labels.contains(project)) && (person.isEmpty || task.isAssigned(to: person))
        }
    }

    private func column(_ status: String) -> some View {
        var tasks = shown.filter { $0.status == status }
        if status == TaskBoard.statuses.last {
            // Done: the last two weeks only
            let since = String(TaskBoard.stamp(Date().addingTimeInterval(-14 * 86_400)).prefix(10))
            tasks = tasks.filter { ($0.updated ?? $0.created) >= since }.sorted { ($0.updated ?? "") > ($1.updated ?? "") }
        } else {
            tasks.sort { ($0.due ?? "9999", $0.number) < ($1.due ?? "9999", $1.number) }
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(status).font(.headline)
                Text("\(tasks.count)").foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(tasks) { card($0) }
                }
                .padding(.bottom, 8)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.primary.opacity(dropTarget == status ? 0.12 : 0.05)))
        .dropDestination(for: String.self) { ids, _ in
            for id in ids { if let task = model.tasks.first(where: { $0.id == id }) { model.move(task, to: status) } }
            return true
        } isTargeted: { dropTarget = $0 ? status : (dropTarget == status ? nil : dropTarget) }
    }

    private func card(_ task: BoardTask) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(task.title).font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                if !task.assignees.isEmpty {
                    Text(task.assignees.map { sameName($0, model.settings.recorderName) ? "Me" : $0 }.joined(separator: ", "))
                        .lineLimit(1)
                }
                if let label = task.labels.first { Text(model.projectName(label)).foregroundStyle(.tertiary).lineLimit(1) }
                Spacer(minLength: 2)
                if task.priority == "high" { Image(systemName: "arrow.up").foregroundStyle(.orange).help("High priority") }
                if !task.references.isEmpty { Image(systemName: "link").foregroundStyle(.tertiary).help("From a call's note") }
                if let due = task.due { DueLabel(due: due, today: model.today, done: task.isDone) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
        .contentShape(Rectangle())
        .onTapGesture { editing = task }
        .draggable(task.id)
    }
}

/// One task, to read and change: title, column, who, project, due date, priority, notes, where it comes from.
struct TaskEditor: View {
    @ObservedObject var model: AppModel
    @State var task: BoardTask
    let close: () -> Void
    @State private var hasDue = false
    @State private var dueDate = Date()

    init(model: AppModel, task: BoardTask, close: @escaping () -> Void) {
        self.model = model
        _task = State(initialValue: task)
        self.close = close
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        _hasDue = State(initialValue: task.due != nil)
        _dueDate = State(initialValue: task.due.flatMap { formatter.date(from: $0) } ?? Date())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(task.id.isEmpty ? "New task" : task.id).font(.caption).foregroundStyle(.secondary)
            TextField("Title", text: $task.title).textFieldStyle(.roundedBorder).font(.title3)
            Form {
                Picker("Column", selection: $task.status) {
                    ForEach(TaskBoard.statuses, id: \.self) { Text($0).tag($0) }
                }
                Picker("For", selection: Binding(
                    get: { task.assignees.first ?? "" }, set: { task.assignees = $0.isEmpty ? [] : [$0] }
                )) {
                    Text("Nobody").tag("")
                    ForEach(people, id: \.self) { Text($0).tag($0) }
                }
                Picker("Project", selection: Binding(
                    get: { task.labels.first ?? "" }, set: { task.labels = $0.isEmpty ? [] : [$0] }
                )) {
                    Text("None").tag("")
                    ForEach(model.projects.filter { !$0.tag.isEmpty }, id: \.tag) { Text($0.name).tag($0.tag) }
                }
                Toggle("Due date", isOn: $hasDue)
                if hasDue { DatePicker("Due by", selection: $dueDate, displayedComponents: .date) }
                Picker("Priority", selection: Binding(get: { task.priority ?? "" }, set: { task.priority = $0.isEmpty ? nil : $0 })) {
                    Text("Normal").tag("")
                    Text("High").tag("high")
                    Text("Medium").tag("medium")
                    Text("Low").tag("low")
                }
            }
            Text("Notes").font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $task.description)
                .font(.callout)
                .frame(minHeight: 90)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.15)))
            ForEach(task.references, id: \.self) { reference in
                Button { if let url = URL(string: reference) { NSWorkspace.shared.open(url) } } label: {
                    Label(Self.describe(reference), systemImage: "link")
                }
                .buttonStyle(.link)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { close() }.keyboardShortcut(.cancelAction)
                Button(task.id.isEmpty ? "Add" : "Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(task.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    private var people: [String] {
        var names = model.taskPeople
        for name in task.assignees where !names.contains(where: { sameName($0, name) }) { names.append(name) }
        return names
    }

    private func save() {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        task.due = hasDue ? formatter.string(from: dueDate) : nil
        task.title = task.title.trimmingCharacters(in: .whitespaces)
        if task.id.isEmpty { model.addTask(task) } else { model.saveTask(task) }
        close()
    }

    /// "Note: 2026-10-29 - Weekly sync" for an Obsidian link, the address otherwise.
    static func describe(_ reference: String) -> String {
        guard reference.hasPrefix("obsidian://"),
              let path = URLComponents(string: reference)?.queryItems?.first(where: { $0.name == "path" })?.value
        else { return reference }
        return "Note: " + URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }
}

/// The evening check of the board: when it last ran, “Check now”, and the tasks it found done, no longer
/// needed or doubled, each with its proof and “Close” / “No”. Nothing is closed without one of the two.
struct BoardCheckBox: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let proposals = model.boardProposals
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "checklist.checked").foregroundStyle(.secondary)
                Text(proposals.isEmpty ? "Evening check" : "Maybe already closed: \(proposals.count)").font(.headline)
                Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if model.boardChecking {
                    ProgressView().controlSize(.small)
                    Text("Checking…").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("Check now") { model.requestBoardCheck() }
                        .help("\(model.services.processing.assistant(for: model.settings.assistant).name) compares the open tasks with the calls, "
                            + "the sessions and the commits since the last check. It closes nothing: it suggests them here.")
                }
            }
            ForEach(proposals, id: \.proposal.id) { item in row(item.proposal, item.task) }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(proposals.isEmpty ? 0.04 : 0.09)))
    }

    private var status: String {
        if let error = model.boardCheck.lastError { return "the last one failed: \(error)" }
        guard model.settings.checksBoard else { return "Automatic checks are off · Settings → Board" }
        guard let last = model.boardCheck.lastRun else {
            return "every evening from \(hour), with the day's calls, sessions and commits"
        }
        let when = last.formatted(.relative(presentation: .named).locale(Locale(identifier: "en_US")))
        return "last run \(when) · every evening from \(hour)"
    }

    /// The check's hour, "7 PM"
    private var hour: String {
        let start = Calendar.current.date(bySettingHour: AppModel.boardCheckHour, minute: 0, second: 0, of: Date()) ?? Date()
        return start.formatted(.dateTime.hour().locale(Locale(identifier: "en_US")))
    }

    /// "duplicate of TASK-5" with the task's title, since the cards do not show their numbers.
    private func readable(_ text: String) -> String {
        var result = text
        for match in text.matches(of: #/TASK-\d+/#).reversed() {
            if let other = model.tasks.first(where: { $0.id == String(text[match.range]) }) {
                result.replaceSubrange(match.range, with: "“\(other.title)” (\(other.id))")
            }
        }
        return result
    }

    private func row(_ proposal: BoardCheck.Proposal, _ task: BoardTask) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(BoardCheck.englishKind(proposal.kind).capitalized)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                    Text(task.title).font(.callout).lineLimit(1)
                    if let label = task.labels.first { Text(model.projectName(label)).font(.caption).foregroundStyle(.tertiary) }
                }
                Text(readable(proposal.why)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .help(proposal.proof.isEmpty ? proposal.why : proposal.proof)
            Spacer(minLength: 8)
            Button("Close") { model.closeProposed(proposal.id) }
                .help("Goes to Done, with the reason at the end of its description")
            Button("No") { model.dismissProposed(proposal.id) }
                .help("Stays as it is and isn't suggested again")
        }
    }
}
