import EngineCore
import Foundation
import Testing

@Suite struct SharedSettingsTests {
    @Test func readsTheAppsChoicesWithItsDefaults() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("impostazioni-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let notes = folder.appendingPathComponent("note")
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("01 - Files/Images"), withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("settings.json")
        let json: [String: Any] = [
            "recorderName": "Elio Rossi", "recordingsFolder": folder.appendingPathComponent("reg").path,
            "vaultFolder": notes.path, "tasksFolder": folder.appendingPathComponent("compiti").path,
        ]
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        let settings = SharedSettings.load(from: file)
        #expect(settings.name == "Elio Rossi")
        #expect(settings.notes.path == notes.path)
        // Nothing chosen: the defaults of the notes' language (Italian, since the file has no noteLanguage), whatever
        // folders the notes folder has
        #expect(settings.notesWithoutProject == "Inbox riunioni")
        #expect(settings.images == "allegati")
        #expect(settings.json["compiti"] == folder.appendingPathComponent("compiti").path
            || ProcessInfo.processInfo.environment["NOTCHSCRIBE_TASKS"] != nil)
        // The English keys, and the Italian ones the skills written before read
        #expect(settings.json["name"] == "Elio Rossi" && settings.json["nome"] == "Elio Rossi")
        #expect(settings.json["notes"] == notes.path && settings.json["note"] == notes.path)
        #expect(settings.json["tasks"] == settings.json["compiti"] && settings.json["language"] == "it")
        // A choice made in the app wins over the defaults
        #expect(SharedSettings.inbox("Riunioni", in: notes) == "Riunioni")
    }

    @Test func withoutTheFileTheDefaults() {
        let settings = SharedSettings.load(from: URL(fileURLWithPath: "/non/esiste/settings.json"))
        #expect(settings.name == NSFullUserName())
        #expect(settings.recordings.lastPathComponent == "Movies")
    }
}
