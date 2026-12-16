import Foundation

/// The app's settings that the engine and the agents need too: who records, where the recordings, the notes and the
/// tasks are. Read from the app's settings.json, with the app's own defaults, so the commands and the skills never
/// carry one person's names or folders. `notchscribe-engine settings` prints them.
public struct SharedSettings: Equatable, Sendable {
    public var name: String
    public var recordings: URL
    public var notes: URL
    /// Inside `notes`: where the notes without a recognised project go
    public var notesWithoutProject: String
    /// Inside `notes`: where the notes' pictures go, one subfolder per project
    public var images: String
    public var tasks: URL
    /// What the notes are saved as: a vault, a plain Markdown folder, Notion pages
    public var destination: NoteDestination
    /// The language of the notes
    public var language: NoteLanguage

    public static var file: URL { UserFolders.current.settings }

    public static func load(from file: URL = SharedSettings.file) -> SharedSettings {
        load(from: file, folders: .current)
    }

    package static func load(from file: URL? = nil, folders: UserFolders) -> SharedSettings {
        let file = file ?? folders.settings
        let json = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        func path(_ key: String) -> URL? {
            (json[key] as? String).flatMap { $0.isEmpty ? nil : folders.location($0) }
        }
        let notes = path("vaultFolder") ?? folders.notes
        // No settings file: a new installation, in English; a file without the choice: Italian, as it was
        let language = json.isEmpty ? .english : (json["noteLanguage"] as? String).flatMap(NoteLanguage.init(rawValue:)) ?? .italian
        // A folder for trying things out wins over the settings, as it always did for the board
        let tasks = folders.tasksOverride ?? path("tasksFolder") ?? folders.tasks
        return SharedSettings(
            name: (json["recorderName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? NSFullUserName(),
            recordings: path("recordingsFolder") ?? folders.recordings,
            notes: notes,
            notesWithoutProject: inbox(json["inboxFolder"] as? String, in: notes, language: language),
            images: images(json["attachmentsFolder"] as? String, in: notes, language: language),
            tasks: tasks, destination: NoteDestination(setting: json["noteDestination"] as? String), language: language)
    }

    /// The chosen one; otherwise "Meetings inbox" ("Inbox riunioni" with the notes in Italian).
    public static func inbox(_ chosen: String?, in notes: URL, language: NoteLanguage = .english) -> String {
        chosen.flatMap { $0.isEmpty ? nil : $0 } ?? language.defaultInbox
    }

    /// The chosen one; otherwise "attachments" ("allegati" with the notes in Italian).
    public static func images(_ chosen: String?, in notes: URL, language: NoteLanguage = .english) -> String {
        chosen.flatMap { $0.isEmpty ? nil : $0 } ?? language.defaultAttachments
    }

    /// For `--json`: the keys the skills read, in English and, for the skills written before, in Italian
    public var json: [String: String] {
        [
            "name": name, "recordings": recordings.path, "notes": notes.path, "notesWithoutProject": notesWithoutProject,
            "images": images, "tasks": tasks.path, "destination": destination.rawValue, "language": language.rawValue,
            "nome": name, "registrazioni": recordings.path, "note": notes.path, "noteSenzaProgetto": notesWithoutProject,
            "immagini": images, "compiti": tasks.path, "destinazione": destination.rawValue, "lingua": language.rawValue,
        ]
    }
}
