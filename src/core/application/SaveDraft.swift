import EngineCore
import Foundation

extension NoteDraft {
    package func saveLocally(
        in package: MeetingPackage, settings: Settings, projectMap: ProjectMap
    ) throws -> (note: URL, transcript: URL?, created: [URL], createdFolders: [URL]) {
        if let registration {
            try registration.checkDestination(settings)
            return try registration.withRegisteredProject(in: settings.notesFolder) { map in
                try routed.saveFiles(in: package, settings: settings, projectMap: map)
            }
        }
        return try saveFiles(in: package, settings: settings, projectMap: projectMap)
    }

    private func saveFiles(
        in package: MeetingPackage, settings: Settings, projectMap: ProjectMap
    ) throws -> (note: URL, transcript: URL?, created: [URL], createdFolders: [URL]) {
        // The pictures not there yet: the ones this save makes (for the guide's example, to take them away)
        let root = self.root ?? settings.notesFolder
        let newImages = images.map { root.appendingPathComponent($0.to) }
            .filter { !FileManager.default.fileExists(atPath: $0.path) }
        // And the folders not there yet that the save may make (the note's, the transcript's, the pictures')
        let folders = ([self.folder, transcriptionsFolder(forNote: target, map: projectMap)]
            + images.map { ($0.to as NSString).deletingLastPathComponent })
            .flatMap { path -> [String] in
                let parts = path.split(separator: "/").map(String.init)
                return parts.indices.map { parts[...$0].joined(separator: "/") }
            }
        let newFolders = Set(folders).map { root.appendingPathComponent($0) }
            .filter { !FileManager.default.fileExists(atPath: $0.path) }
        let saved = try save(
            package: package, notes: settings.notesFolder, map: projectMap,
            plain: settings.destination.isPlain, language: settings.notesLanguage,
            createBase: (settings.callsBase ?? "auto") == "auto")
        return (saved.note, saved.transcript,
                newImages.filter { FileManager.default.fileExists(atPath: $0.path) },
                newFolders.filter { FileManager.default.fileExists(atPath: $0.path) })
    }

    /// Only accepted proposals become tasks, after a successful local or remote save.
    package func tasksToAdd(afterSaving note: URL, settings: Settings, existing: [BoardTask]) -> [BoardTask] {
        let link = BoardTask.noteLink(note, obsidian: settings.destination == .obsidian)
        // Only the open ones (a task done before may come back with the same title), by title and project: the same
        // title for two projects is two tasks
        var open = existing.filter { !$0.isDone }
        var additions: [BoardTask] = []
        for task in NoteDraft.mergingSameTask(tasks.filter(\.keep))
        where !isAlreadyOpen(title: task.title, project: task.project, among: open) {
            let people = task.people.isEmpty ? [settings.recorderName] : task.people
            // Also mine when I do it with others
            let mine = people.contains { sameName($0, settings.recorderName) }
            let quote = task.quote.map { "“\($0)”\n\n" } ?? ""
            let addition = BoardTask(
                title: task.title, status: mine ? BoardStatus.todo : BoardStatus.waiting, assignees: people,
                labels: task.project.flatMap { $0.isEmpty ? nil : [$0] } ?? [], due: task.due,
                references: [link.absoluteString],
                description: quote + settings.notesLanguage.taskFromCall + note.deletingPathExtension().lastPathComponent)
            additions.append(addition)
            open.append(addition)
        }
        return additions
    }
}
