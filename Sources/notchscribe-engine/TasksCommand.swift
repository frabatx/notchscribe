import EngineCore
import Foundation

/// `notchscribe-engine tasks`: the task board for Claude and the terminal, without editing its files by hand.
func runTasksCommand(_ args: [String]) throws {
    let settings = SharedSettings.load()
    let board = TaskBoard(folder: settings.tasks)
    let vault = settings.notes
    let map = ProjectMap.load(vault: vault)
    var options: [String: String] = [:]
    var flags = Set<String>()
    var positional: [String] = []
    var index = 0
    while index < args.count {
        let arg = args[index]
        if ["--all", "--mine", "--json"].contains(arg) {
            flags.insert(arg)
        } else if arg.hasPrefix("--"), index + 1 < args.count {
            options[arg] = args[index + 1]
            index += 1
        } else {
            positional.append(arg)
        }
        index += 1
    }
    let me = ProcessInfo.processInfo.environment["NOTCHSCRIBE_ME"].flatMap { $0.isEmpty ? nil : $0 } ?? settings.name
    // A project by its tag or its name in the map
    let tag = { (project: String) -> String in
        map?.projects.first { $0.tag == project || $0.name.localizedCaseInsensitiveCompare(project) == .orderedSame }?.tag ?? project
    }
    let column = { (name: String) -> String in
        let english = BoardStatus.italian.first { $0.key.localizedCaseInsensitiveCompare(name) == .orderedSame }?.value ?? name
        guard let found = TaskBoard.statuses.first(where: { $0.localizedCaseInsensitiveCompare(english) == .orderedSame }) else {
            print("Unknown column: \(name). The columns are: \(TaskBoard.statuses.joined(separator: ", "))")
            exit(1)
        }
        return found
    }
    let priorities = ["alta": "high", "media": "medium", "bassa": "low", "high": "high", "medium": "medium", "low": "low"]

    if let title = options["--add"] {
        let references = options["--note"].map { [BoardTask.noteLink($0)] } ?? []
        let task = try board.add(BoardTask(
            title: title, status: options["--status"].map(column) ?? TaskBoard.statuses[0],
            assignees: [options["--for"] ?? me], labels: options["--project"].map { [tag($0)] } ?? [],
            due: options["--due"], priority: options["--priority"].flatMap { priorities[$0.lowercased()] },
            references: references, description: options["--description"] ?? ""))
        print("Added \(task.id): \(task.title)")
        return
    }
    if let id = options["--move"] ?? options["--done"] {
        guard var task = board.find(id) else {
            print("\(id) is not on the board")
            exit(1)
        }
        if options["--done"] != nil {
            task.close(reason: options["--reason"], note: options["--note"], language: settings.language)
        } else if let due = options["--due"], positional.isEmpty {
            guard due.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else {
                print("Write the due date as YYYY-MM-DD: \(due)")
                exit(1)
            }
            task.due = due
            try board.save(task)
            print("\(task.id) → due \(due): \(task.title)")
            return
        } else {
            task.status = column(positional.first ?? "")
        }
        try board.save(task)
        print("\(task.id) → \(task.status): \(task.title)")
        return
    }
    if let note = options["--import-todo"] {
        let markdown = try String(contentsOf: URL(fileURLWithPath: note), encoding: .utf8)
        let existing = Set(board.load().map(\.title))
        try board.prepare(labels: map?.projects.map(\.tag).filter { !$0.isEmpty } ?? [])
        var added = 0
        for task in tasksFromTodoNote(markdown, owner: options["--for"] ?? me) where !existing.contains(task.title) {
            let saved = try board.add(task)
            print("  \(saved.id): \(saved.title)")
            added += 1
        }
        print("Brought onto the board: \(added) tasks")
        return
    }

    // The list, column by column
    let today = String(TaskBoard.stamp(Date()).prefix(10))
    var tasks = board.load()
    if flags.contains("--mine") { tasks = tasks.filter { $0.isAssigned(to: me) } }
    if let person = options["--for"] { tasks = tasks.filter { $0.isAssigned(to: person) } }
    if let project = options["--project"] { tasks = tasks.filter { $0.labels.contains(tag(project)) } }
    let chosen = options["--status"].map { $0.components(separatedBy: ",").map { column($0.trimmingCharacters(in: .whitespaces)) } }
    if let chosen {
        tasks = tasks.filter { chosen.contains($0.status) }
        if chosen.contains(TaskBoard.statuses.last!) { flags.insert("--all") }
    }
    if flags.contains("--json") {
        print(TaskSummary.json(flags.contains("--all") ? tasks : tasks.filter { !$0.isDone }))
        return
    }
    print("Board: \(board.folder.path)")
    for status in TaskBoard.statuses where (status != TaskBoard.statuses.last || flags.contains("--all")) && chosen?.contains(status) != false {
        let column = tasks.filter { $0.status == status }
        print("\n\(status) (\(column.count))")
        for task in column.sorted(by: { ($0.due ?? "9999", $0.number) < ($1.due ?? "9999", $1.number) }) {
            var parts = ["  \(task.id) · \(task.title)"]
            if !task.assignees.isEmpty { parts.append(task.assignees.map { "@\($0)" }.joined(separator: ", ")) }
            if !task.labels.isEmpty { parts.append(task.labels.joined(separator: ", ")) }
            if let due = task.due { parts.append("due \(due)\(task.isLate(today: today) ? " (late)" : "")") }
            print(parts.joined(separator: " · "))
        }
    }
}
