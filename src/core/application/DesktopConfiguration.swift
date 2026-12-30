import EngineCore
import Foundation

/// Desktop overrides live outside settings.json so an older app never rewrites them.
package struct DesktopConfiguration: Decodable {
    package var recorderName, language, recordings, tasks, vault, destination, inbox, pictures: String?
    package var assistant, model, database, databaseName: String?
    package var notionDisconnected: Bool?
    package var callsBase: String?

    package static var directory: URL {
        if let root = ProcessInfo.processInfo.environment["NOTCHSCRIBE_DESKTOP_DATA"], !root.isEmpty {
            return URL(fileURLWithPath: root, isDirectory: true)
        }
        return UserFolders.current.support.deletingLastPathComponent().appendingPathComponent("Notchscribe Desktop")
    }

    package static func load(at folder: URL = directory) -> Self {
        guard !CommandLine.arguments.contains("--test-record"),
              let data = try? Data(contentsOf: folder.appendingPathComponent("preferences.json")),
              let config = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return config
    }

    package var shared: SharedSettings {
        var result = SharedSettings.load()
        if let name = recorderName, !name.isEmpty { result.name = name }
        if let path = recordings, !path.isEmpty { result.recordings = URL(fileURLWithPath: path) }
        if let path = tasks, !path.isEmpty, UserFolders.current.tasksOverride == nil { result.tasks = URL(fileURLWithPath: path) }
        if let path = vault, !path.isEmpty { result.notes = URL(fileURLWithPath: path) }
        if let language, let value = NoteLanguage(rawValue: language) { result.language = value }
        if let destination { result.destination = NoteDestination(setting: destination) }
        if let inbox { result.notesWithoutProject = SharedSettings.inbox(inbox, in: result.notes, language: result.language) }
        if let pictures { result.images = SharedSettings.images(pictures, in: result.notes, language: result.language) }
        return result
    }

    package func apply(to value: inout Settings) {
        let user = shared
        value.recorderName = user.name
        value.tasksFolder = user.tasks.path
        value.vaultFolder = user.notes.path
        value.callsBase = callsBase
        value.noteDestination = user.destination.rawValue
        value.inboxFolder = user.notesWithoutProject
        value.attachmentsFolder = user.images
        if let language { value.noteLanguage = language }
        if let model { value.noteModel = model }
        if let assistant { value.assistant = assistant == "automatic" ? nil : assistant }
        if notionDisconnected == true { value.notionDataSource = nil; value.notionDataSourceName = nil }
        else if let database, !database.isEmpty {
            value.notionDataSource = database
            value.notionDataSourceName = databaseName
        }
    }
}
