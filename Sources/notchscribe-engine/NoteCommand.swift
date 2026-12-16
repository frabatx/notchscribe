import EngineCore
import Foundation

/// `notchscribe-engine note`: files the transcript of a recording for a note written by hand (the note skill),
/// as the app does for the notes it saves.
func runNoteCommand(_ args: [String]) throws {
    var recording: URL?
    var note: String?
    var when: String?
    var withProperties = true
    let settings = SharedSettings.load()
    var vault = settings.notes
    var index = 0
    while index < args.count {
        let value = index + 1 < args.count ? args[index + 1] : ""
        switch args[index] {
        case "--note": note = value; index += 1
        case "--date": when = value; index += 1
        case "--no-properties": withProperties = false
        case "--vault": vault = URL(fileURLWithPath: value); index += 1
        default: recording = URL(fileURLWithPath: args[index])
        }
        index += 1
    }
    guard let recording, let note else {
        print("usage: notchscribe-engine note FOLDER --note NOTE [--date YYYY-MM-DDTHH:MM] [--no-properties] [--vault V]")
        exit(2)
    }
    // Day and time: from the folder's name, or given
    let dated = #"^\d{4}-\d{2}-\d{2}( \d{2}-\d{2}(-\d{2})?)?"#
    if let when, when.range(of: #"^\d{4}-\d{2}-\d{2}(T\d{2}:\d{2})?$"#, options: .regularExpression) == nil {
        print("Write --date like this: 2026-09-24T10:14 (or just 2026-09-24)")
        exit(2)
    }
    if when == nil, recording.lastPathComponent.range(of: dated, options: .regularExpression) == nil {
        print("The folder \"\(recording.lastPathComponent)\" does not say when the call was: add --date YYYY-MM-DDTHH:MM")
        exit(2)
    }
    guard let map = ProjectMap.load(vault: vault) else {
        print("The project map is missing: \(vault.appendingPathComponent(ProjectMap.noteName).path)")
        exit(1)
    }
    if !settings.destination.isFolder, !args.contains("--vault") {
        print("The notes go to Notion: the app saves them (process the recording again from its menu). For a notes folder use --vault")
        exit(1)
    }
    // The note: a path in the vault, or a whole one
    let noteURL = (note as NSString).isAbsolutePath ? UserFolders.current.location(note) : vault.appendingPathComponent(note)
    let filed = try filingTranscript(
        recording: recording, note: noteURL, vault: vault, map: map, when: when, properties: withProperties,
        plain: settings.destination.isPlain, language: NoteLanguage.load())
    print("transcript: \(filed.transcript.path)\(filed.written ? "" : " (already there: left as it is)")")
    print("note: \(noteURL.path), with the link to the transcript\(withProperties ? " and the call's properties" : "")")
}
