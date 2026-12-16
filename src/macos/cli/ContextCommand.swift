import ApplicationCore
import EngineCore
import EngineMac
import Foundation

/// `notchscribe-engine context`: which call this is (the Teams meeting open now, or `--title`), its project in the
/// vault's map and the notes to look at before talking. For the app's call card and for Claude.
func runContextCommand(_ args: [String], processing: Processing) async {
    var title: String?
    var people: [String] = []
    var vault = SharedSettings.load().notes
    var index = 0
    while index < args.count {
        let value = index + 1 < args.count ? args[index + 1] : ""
        switch args[index] {
        case "--title": title = value; index += 1
        case "--people": people = value.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }; index += 1
        case "--vault": vault = URL(fileURLWithPath: value); index += 1
        default: break
        }
        index += 1
    }
    guard let map = ProjectMap.load(vault: vault) else {
        print("The project map is missing: \(vault.appendingPathComponent(ProjectMap.noteName).path)")
        exit(1)
    }
    let titles = title.map { [$0] } ?? meetingTitles(fromWindowTitles: teamsWindowTitles())
    if title == nil { print("Teams meetings open: \(titles.isEmpty ? "none" : titles.joined(separator: " · "))") }
    let context = callContext(map: map, titles: titles, people: people)
    print("Meeting: \(context.meeting ?? "not recognized")")
    if let project = context.project {
        print("Project: \(project.name)\(project.client.isEmpty ? "" : " · \(project.client)") · tag \(project.tag)")
        if !project.codeFolders.isEmpty { print("Code: \(project.codeFolders.joined(separator: ", "))") }
    } else {
        print("Project: not recognized")
    }
    let notes = relatedNotes(vault: vault, map: map, project: context.project, meeting: context.meeting, people: people)
    print(notes.isEmpty ? "No related notes" : "Notes to look at:")
    for note in notes { print("  \(note.date) · \(note.title) (\(note.reason))\n    \(vault.appendingPathComponent(note.path).path)") }
    guard args.contains("--briefing") else { return }

    // The briefing: the notes' key parts and the open tasks, read by Claude
    let highlighted = notes.map { note in
        (note: note, highlights: noteHighlights((try? String(contentsOf: vault.appendingPathComponent(note.path), encoding: .utf8)) ?? ""))
    }
    let me = ProcessInfo.processInfo.environment["NOTCHSCRIBE_ME"].flatMap { $0.isEmpty ? nil : $0 } ?? SharedSettings.load().name
    let tasks = callTasks(TaskBoard(folder: SharedSettings.load().tasks).load(), project: context.project, people: people)
    let prompt = Briefing.prompt(
        meeting: context.meeting, project: context.project, people: people, notes: highlighted, tasks: tasks, recorder: me,
        today: String(TaskBoard.stamp(Date()).prefix(10)), language: NoteLanguage.load())
    let started = Date()
    guard let answer = try? await processing.askClaude(prompt, model: "sonnet", timeout: nil, apiKey: nil) else {
        print("Claude did not answer")
        exit(1)
    }
    print(String(format: "\nClaude's briefing (%.0f s):", Date().timeIntervalSince(started)))
    for line in Briefing.parse(answer).lines { print("  \(line.kind.rawValue) \(line.text)") }
}
