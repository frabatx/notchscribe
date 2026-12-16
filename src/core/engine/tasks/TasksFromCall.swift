import Foundation

/// Two tasks of a call are for the same project: the same tag (in any case), or one of them without a project, which
/// may be any. Two tasks with the same title for two projects are two tasks.
public func sameProject(_ a: String?, _ b: String?) -> Bool {
    let key = { (project: String?) in (project ?? "").trimmingCharacters(in: .whitespaces).lowercased() }
    return key(a).isEmpty || key(b).isEmpty || key(a) == key(b)
}

/// Whether a task of the call is already open on the board: the same title, for the same project (a task without
/// project, on either side, may be any). "Send the report" open for Alfa does not stop the one for Beta.
public func isAlreadyOpen(title: String, project: String?, among tasks: [BoardTask]) -> Bool {
    tasks.contains { task in
        !task.isDone && task.title == title
            && (task.labels.isEmpty || task.labels.contains { sameProject($0, project) })
    }
}
