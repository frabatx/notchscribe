import Foundation

/// The panel sends task values, never a filename or board path to write to.
/// Existing Markdown files keep their references, additional fields and other sections.
package struct DesktopBoard {
    struct Edit: Decodable {
        let title, status, description: String
        let assignees, labels: [String]
        let due, priority: String?
    }
    struct Request: Decodable {
        let action: String
        var original: TaskSummary?
        var edit: Edit?
    }
    struct Snapshot: Encodable {
        var tasks: [TaskSummary] = []
        var owner = ""
        var people: [String] = []
        var projects: [String: String] = [:]
        var error: String?
    }
    struct Issue: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    let board: TaskBoard
    let notes: URL
    let owner: String

    package init(settings: SharedSettings) {
        board = TaskBoard(folder: settings.tasks)
        notes = settings.notes
        owner = settings.name.isEmpty ? "You" : settings.name
    }

    package static func validLine(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            text.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
    }

    package static func validDate(_ value: String) -> Bool {
        guard value.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil else { return false }
        let parts = value.split(separator: "-").compactMap { Int($0) }
        return DateComponents(calendar: Calendar(identifier: .gregorian),
                              year: parts[0], month: parts[1], day: parts[2]).isValidDate
    }

    func apply(_ request: Request) throws -> Snapshot {
        var tasks = try board.loadChecked()
        if request.action != "list" {
            guard let edit = request.edit, Self.validLine(edit.title),
                  (edit.assignees + edit.labels).allSatisfy(Self.validLine),
                  BoardStatus.all.contains(edit.status),
                  edit.priority.map({ ["low", "medium", "high"].contains($0) }) ?? true,
                  !edit.description.contains("<!-- SECTION:DESCRIPTION:END -->")
            else { throw Issue(message: "Check the title, status, people and project.") }
            if let date = edit.due, !Self.validDate(date) {
                throw Issue(message: "Enter a valid due date as YYYY-MM-DD.")
            }
            var task = BoardTask(title: edit.title)
            if request.action == "save", let original = request.original {
                let found = tasks.filter { $0.id == original.id }
                guard found.count == 1, let current = found.first, TaskSummary(current) == original else {
                    throw Issue(message: "This task changed elsewhere. Cancel and refresh before editing it again.")
                }
                task = current
            } else if request.action != "add" || request.original != nil {
                throw Issue(message: "Select a task first.")
            }
            task.title = edit.title.trimmingCharacters(in: .whitespaces)
            task.description = edit.description
            task.status = edit.status
            task.assignees = edit.assignees
            task.labels = edit.labels
            task.due = edit.due
            task.priority = edit.priority
            if request.action == "add" { try board.add(task) }
            else { try board.save(task) }
            tasks = try board.loadChecked()
        }
        let projects = ProjectMap.load(vault: notes)?.projects ?? []
        var labels: [String: String] = [:]
        for project in projects where !project.tag.isEmpty { labels[project.tag] = project.name }
        for label in tasks.flatMap(\.labels) where labels[label] == nil { labels[label] = label }
        let people = Set(tasks.flatMap(\.assignees) + projects.flatMap(\.people)).subtracting(["", owner])
        return Snapshot(tasks: tasks.map(TaskSummary.init), owner: owner, people: [owner] + people.sorted(), projects: labels)
    }

    package func response(_ data: Data) throws -> Data {
        let input = try JSONDecoder().decode(Request.self, from: data)
        let result: Snapshot
        do { result = try apply(input) }
        catch { result = Snapshot(error: (error as? Issue)?.message ?? "Could not read or update the task board. Check permissions.") }
        return try JSONEncoder().encode(result)
    }
}
