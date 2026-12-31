import Foundation
import EngineCore
import ApplicationCore
#if canImport(EngineMac)
import EngineMac
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Settings operations are separate from recording requests. In particular a
/// meeting or a project cannot run an installer or select a credential.
struct SettingsCommand: Decodable {
    let action: String
    let token, database, source, folder: String?
    typealias Result = [String: String]

    static func run(_ data: Data) async -> Data {
        let response: Result
        do { response = try await JSONDecoder().decode(Self.self, from: data).perform() }
        catch {
            let message = (error as? NotionError)?.errorDescription ?? (error as? ProjectIssue)?.errorDescription
            response = ["error": message ?? "Operation failed. Check access and try again."]
        }
        return (try? JSONEncoder().encode(response)) ?? Data()
    }

    private func perform() async throws -> Result {
        if action == "findBases", let folder, !folder.isEmpty, (folder as NSString).isAbsolutePath {
            let paths = try CallsBase.choices(in: URL(fileURLWithPath: folder, isDirectory: true))
            return ["paths": String(decoding: try JSONEncoder().encode(paths), as: UTF8.self),
                    "suggested": CallsBase.suggested(in: paths) ?? ""]
        }
        let config = DesktopConfiguration.load()
        let shared = config.shared
        var settings = Settings.defaults
        #if canImport(EngineMac)
        // Capture the original installation before applying any Desktop overrides.
        let original = (try? Data(contentsOf: SharedSettings.file)).flatMap { try? JSONDecoder().decode(Settings.self, from: $0) }
        if let original { settings = original }
        let tools = MacTools()
        let notionKey = KeychainSecret(service: "it.frabatx.notchscribe.notion", account: "integration", label: "notchscribe — Notion integration")
        let apiKey = KeychainSecret(service: "it.frabatx.notchscribe.anthropic", account: "api-key", label: "notchscribe — Anthropic API key")
        #endif
        config.apply(to: &settings)
        if action == "defaults" {
            var values: Result = ["name": shared.name, "language": shared.language.rawValue,
                "destination": shared.destination.rawValue, "vault": shared.notes.path, "tasks": shared.tasks.path,
                "inbox": settings.inboxFolder ?? "", "pictures": settings.attachmentsFolder ?? "",
                "database": settings.notionDataSource ?? "", "databaseName": settings.notionDataSourceName ?? "",
                "model": settings.noteModelName]
            #if canImport(EngineMac)
            if let original {
                values["macRecordings"] = original.recordingsFolder
                values["macCallsBase"] = original.callsBase ?? "auto"
                values["macCaptions"] = original.liveCaptionLocale ?? "it_IT"
                values["macStop"] = String(original.stopWhenCallEnds ?? true)
                let presets = original.presets.map { preset in
                    ["name": Settings.italianPresetNames[preset.name] ?? preset.name, "source": preset.source.rawValue, "headphones": String(preset.headphones)]
                }
                values["macPresets"] = String(decoding: try JSONEncoder().encode(presets), as: UTF8.self)
            }
            let command = tools.claudeCommand
            values["assistant"] = config.launcher?.provider ?? (command.usesProfile ? "claude" : settings.assistant ?? "automatic")
            values["profile"] = command.usesProfile ? command.title : ""
            values["claude"] = command.executable?.path ?? ""
            values["codex"] = tools.codexURL?.path ?? ""
            #endif
            return values
        }
        #if canImport(EngineMac)
        if action == "forgetKey" || action == "disconnect" {
            try (action == "forgetKey" ? apiKey : notionKey).remove()
            return ["message": "Removed from Keychain."]
        }
        #endif
        if action == "testKey" || action == "storeKey" {
            var key = token ?? ""
            #if canImport(EngineMac)
            if key.isEmpty { key = apiKey.read() ?? "" }
            #endif
            guard key.hasPrefix("sk-ant-") else { throw ProjectIssue("Enter an Anthropic API key.") }
            var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models?limit=1")!)
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            let (_, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ProjectIssue("Could not verify the API key.") }
            #if canImport(EngineMac)
            if action == "storeKey" { try apiKey.save(key) }
            #endif
            return ["message": action == "storeKey" ? "Key verified and saved." : "Key verified."]
        }
        if action == "callsBase" {
            var directory: ObjCBool = false
            guard shared.destination == .obsidian, let folder, !folder.isEmpty,
                  URL(fileURLWithPath: folder).standardizedFileURL.path == shared.notes.standardizedFileURL.path,
                  FileManager.default.fileExists(atPath: shared.notes.path, isDirectory: &directory), directory.boolValue else {
                throw ProjectIssue("Save the Obsidian vault first, then reopen Notes.")
            }
            if CallsBase.suggested(in: try CallsBase.choices(in: shared.notes)) != nil {
                return ["message": "Existing call list found. Left unchanged."]
            }
            return ["message": try CallsBase.create(in: shared.notes)
                ? "Created Calls.base in the vault." : "Calls.base already exists. Left unchanged."]
        }
        let moving = action == "count" || action == "transfer"
        let needsNotion = !moving || source == "notion" || settings.destination == .notion
        var client: NotionClient?
        if needsNotion {
            var secret = token ?? ""
            #if canImport(EngineMac)
            if secret.isEmpty { secret = notionKey.read() ?? "" }
            #else
            if secret.isEmpty { secret = ProcessInfo.processInfo.environment["NOTCHSCRIBE_NOTION_TOKEN"] ?? "" }
            #endif
            guard !secret.isEmpty else { throw ProjectIssue("Connect your Notion integration first.") }
            let notion = NotionClient(token: secret)
            client = notion
            if action == "databases" || action == "connect" {
                let name = try await notion.me()
                let sources = try await notion.dataSources()
                #if canImport(EngineMac)
                if action == "connect" { try notionKey.save(secret) }
                #endif
                var values: Result = ["message": name, "account": name]
                for item in sources { values["db_" + item.id] = item.name }
                return values
            }
            if action == "callViews", let database, !database.isEmpty {
                let added = try await notion.createCallViews(in: database)
                return ["message": added.isEmpty ? "The call views already exist." : "Created " + added.joined(separator: ", ") + "."]
            }
            if action == "schema" || action == "prepare", let database, !database.isEmpty {
                let schema = try await notion.schema(of: database)
                if action == "prepare", !schema.missing.isEmpty {
                    try await notion.addMissingProperties(to: database, schema: schema)
                    return ["message": "Missing properties added."]
                }
                return ["message": schema.missing.isEmpty ? "Database ready." : "Missing properties · " + schema.missing.joined(separator: ", ")]
            }
        }
        guard moving, let source, let kind = NoteDestination(rawValue: source) else { throw ProjectIssue("Choose a database or source.") }
        func place(_ kind: NoteDestination, _ path: String?) throws -> TransferPlace {
            if kind == .notion {
                guard let id = settings.notionDataSource, !id.isEmpty else { throw ProjectIssue("Save a Notion database first.") }
                return .notion(id)
            }
            var isDirectory: ObjCBool = false
            guard let path, !path.isEmpty, FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { throw ProjectIssue("Choose existing folders.") }
            return .folder(URL(fileURLWithPath: path).resolvingSymlinksInPath(), plain: kind.isPlain)
        }
        let from = try place(kind, folder), to = try place(settings.destination, settings.vaultFolder)
        guard from != to else { throw ProjectIssue("Choose a different source.") }
        if case .folder(let a, _) = from, case .folder(let b, _) = to,
           a.path == b.path || relativeFilePath(a, in: b) != nil || relativeFilePath(b, in: a) != nil {
            throw ProjectIssue("Choose separate source and destination folders.")
        }
        var map = ProjectMap(projects: [])
        for case .folder(let url, _) in [from, to] {
            if let found = ProjectMap.load(vault: url) { map = found; break }
        }
        let result = try await transferCalls(from: from, to: to, client: client, map: map,
            attachments: settings.noteAttachments, inbox: settings.noteInbox, recorder: settings.recorderName,
            register: DesktopConfiguration.directory.appendingPathComponent("transfers.json"),
            dryRun: action == "count", folders: FolderChoices.load(from: UserFolders.current.support.appendingPathComponent("cartelle-note.json")),
            language: shared.language, createBase: (settings.callsBase ?? "auto") == "auto") { _ in }
        return ["message": "\(result.total) found · \(result.done) copied · \(result.skipped) skipped · \(result.failed.count) failed",
                "total": String(result.total)]
    }
}
