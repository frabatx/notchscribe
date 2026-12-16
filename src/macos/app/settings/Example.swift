import AppKit
import ApplicationCore
import EngineCore
import EngineMac
import Foundation

/// The guide's example: a made-up call that travels inside the app (resources/example: a transcript and a picture).
/// The guide copies it among the recordings, the assistant drafts its note as for a real call, the user saves it
/// where the notes go: the whole round before the first real call. Its tasks never go on the board, and "Remove
/// the example" takes away exactly what it made.
enum ExampleCall {
    /// Keep the on-disk marker and receipt name stable so the guide can find previous trials.
    static let marker = "(esempio notchscribe)"

    static var bundled: URL? {
        Bundle.main.resourceURL.map { $0.appendingPathComponent("example") }
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    /// What saving the example made, to take it away: the files and the folders the save created, or the Notion
    /// page with the pages of projects and people made for it.
    struct Record: Codable {
        var files: [String]
        var folders: [String]?
        var notionPage: String?
        var notionCreated: [String]?
    }

    static func recordURL(_ folder: URL) -> URL { folder.appendingPathComponent("esempio.json") }

    static func record(_ record: Record, in folder: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try? encoder.encode(record).write(to: recordURL(folder), options: .atomic)
    }

    static func record(in folder: URL) -> Record? {
        (try? Data(contentsOf: recordURL(folder))).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
    }
}

/// Where the example is, as the guide shows it
enum ExampleState: Equatable {
    case none
    /// The assistant is writing its note
    case working
    /// The draft is ready to be looked at in the panel
    case draft
    case saved(note: URL?)
    case discarded
    case failed(String)
}

extension AppModel {
    /// The example recordings among the recordings, the latest first
    var exampleFolders: [URL] {
        let root = URL(fileURLWithPath: settings.recordingsFolder)
        return ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            // The name alone is not enough: a recording of the user's own could have it
            .filter { $0.lastPathComponent.contains(ExampleCall.marker) && isExample($0) }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    func isExample(_ folder: URL) -> Bool {
        (try? MeetingPackage(folder: folder).readInfo())?.example == true
    }

    var exampleState: ExampleState {
        guard let folder = exampleFolders.first else { return .none }
        if let job = jobs.job(for: folder) {
            return job.failure.map(ExampleState.failed) ?? .working
        }
        let decision = (try? Data(contentsOf: folder.appendingPathComponent("nota-esito.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        if let decision {
            guard decision["esito"] as? String == "salvata" else { return .discarded }
            let note = (decision["nota"] as? String).flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : URL(string: $0) }
            return .saved(note: note)
        }
        return FileManager.default.fileExists(atPath: folder.appendingPathComponent("nota-bozza.json").path) ? .draft : .none
    }

    /// Keep the trial fictional even when a real name has been entered in the setup guide.
    func startExample() throws {
        guard let source = ExampleCall.bundled else {
            throw ProcessingError.failed("notchscribe", "the example is not inside the app")
        }
        let now = Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let folder = URL(fileURLWithPath: settings.recordingsFolder)
            .appendingPathComponent("\(formatter.string(from: now)) \(ExampleCall.marker)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source.appendingPathComponent("frames"), to: folder.appendingPathComponent("frames"))
        formatter.dateFormat = "yyyy-MM-dd"
        let recorder = "Sara Neri"
        let transcript = try String(contentsOf: source.appendingPathComponent("transcript.md"), encoding: .utf8)
            .replacingOccurrences(of: "{{RECORDER}}", with: recorder)
            .replacingOccurrences(of: "{{DATE}}", with: formatter.string(from: now))
        try transcript.write(to: folder.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
        try MeetingPackage(folder: folder).writeInfo(MeetingInfo(
            title: "Example call", started: now, recorder: recorder, source: "teams", preset: "Example", headphones: true,
            obsidianFolder: nil, windowTitles: ["[Alfa] Weekly sync (example) | Example | example@example.com"],
            voiceLibrary: false, example: true))
        AppLog.write("guide's example: \(folder.lastPathComponent)")
        prepareNote(folder)
    }

    /// The example's draft in the panel (the guide asks the app, which has the panel)
    func openExampleDraft() {
        guard let folder = exampleFolders.first,
              let url = URL(string: "notchscribe://rivedi?cartella=\(folder.path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")")
        else { return }
        NSWorkspace.shared.open(url)
    }

    /// Takes the example away (after asking, with `ask`): its recordings and everything saving it made, the note's
    /// files and the folders made for them (to the Trash), or its Notion page with its decisions and the projects and
    /// people made for it (to Notion's trash). Nothing that was there before is touched.
    func removeExample(ask: Bool = true) {
        guard !savingNote else { return }
        let folders = exampleFolders
        guard !folders.isEmpty else { return }
        let records = folders.compactMap(ExampleCall.record(in:))
        let files = records.flatMap(\.files).filter { FileManager.default.fileExists(atPath: $0) }
        let pages = records.compactMap(\.notionPage)
        let made = records.flatMap { $0.notionCreated ?? [] }
        if ask {
            var what = ["the example recording"]
            if !files.isEmpty { what.append("the saved note, with its transcript and pictures (\(files.count) \(files.count == 1 ? "file" : "files"))") }
            if !pages.isEmpty { what.append("the Notion page and its decisions") }
            if !made.isEmpty { what.append("the project and the people the example created on Notion") }
            let alert = NSAlert()
            alert.messageText = "Remove the example?"
            alert.informativeText = "This removes " + what.joined(separator: ", ") + ". Files go to the Mac's Trash, pages "
                + "to Notion's trash: they can still be recovered. Nothing that was there before is touched."
            alert.addButton(withTitle: "Remove")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        for path in files { try? FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil) }
        // The folders the save made, the deepest first, only if nothing else is in them now
        for path in records.flatMap({ $0.folders ?? [] }).sorted(by: { $0.count > $1.count }) {
            let left = ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? ["?"]).filter { $0 != ".DS_Store" }
            if left.isEmpty { try? FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil) }
        }
        for folder in folders {
            jobs.remove(folder)
            removePendingDraft(in: folder)
            try? FileManager.default.trashItem(at: folder, resultingItemURL: nil)
        }
        if let client = services.notionClient, !pages.isEmpty || !made.isEmpty {
            Task {
                for page in pages {
                    do { try await client.trashNoteWithDecisions(page) } catch {
                        AppLog.write("example: Notion page not removed (\(error.localizedDescription))")
                    }
                }
                for page in made { _ = try? await client.call("PATCH", "pages/\(page)", json: ["in_trash": true]) }
            }
        }
        if case .review(_, let folder) = phase, folders.contains(folder) { phase = .idle }
        AppLog.write("guide's example removed")
        objectWillChange.send()
    }
}

extension NotionClient {
    /// A note's page to Notion's trash, with the rows of its decisions (its transcript goes with it, being inside).
    func trashNoteWithDecisions(_ address: String) async throws {
        guard let id = address.range(of: #"[0-9a-f]{32}$"#, options: .regularExpression).map({ String(address[$0]) }) else { return }
        let page = try await call("GET", "pages/\(id)")
        let properties = page["properties"] as? [String: [String: Any]] ?? [:]
        // "Decisions" in the structure the app makes now, "Decisioni" in the one it made before
        let decisions = properties.first { ["decisions", "decisioni"].contains($0.key.lowercased()) }
            .flatMap { ($0.value["relation"] as? [[String: Any]])?.compactMap { $0["id"] as? String } } ?? []
        for decision in decisions { try await call("PATCH", "pages/\(decision)", json: ["in_trash": true]) }
        try await call("PATCH", "pages/\(id)", json: ["in_trash": true])
    }
}
