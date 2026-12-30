import Foundation
import ApplicationCore
import EngineCore

/// Only an executable selected in desktop preferences may run. A missing profile
/// is an error, never a reason to search PATH or switch accounts.
struct WindowsAgent: ToolRunner, SecretStore {
    let provider: String?
    let executable: URL?
    var claudeCommand: ClaudeCommand {
        if provider == "api" { return .standard(executable) }
        guard provider == "claude", let executable else { return .invalidProfile }
        return .profile(name: executable.lastPathComponent, executable: executable)
    }
    var codexURL: URL? { provider == "codex" ? executable : nil }
    var engineURL: URL? { nil }
    var pythonURL: URL { FileManager.default.temporaryDirectory }
    var plugin: URL? { nil }
    var codexModel: String? { nil }
    var exists: Bool { read() != nil }
    func read() -> String? { provider == "api" ? ProcessInfo.processInfo.environment["NOTCHSCRIBE_DESKTOP_API_KEY"] : nil }
    func save(_ value: String) throws { throw CocoaError(.fileWriteNoPermission) }
    func remove() throws { throw CocoaError(.fileWriteNoPermission) }

    func execute(
        _ executable: URL, arguments: [String], in folder: URL, apiKey: String?, input: URL?,
        timeout: TimeInterval?, priority: ToolPriority, onLine: @escaping (String) -> Void
    ) async throws -> (status: Int32, lines: [String]) {
        guard executable == self.executable, apiKey == nil || provider == "api",
              FileManager.default.fileExists(atPath: executable.path),
              (input != nil || arguments == ["debug", "models"]) else { throw CocoaError(.fileReadNoPermission) }
        let process = Process()
        process.executableURL = executable
        process.currentDirectoryURL = folder
        // Foundation on Windows drops a standalone empty argument. Keep the
        // empty tool allowlist attached to its flag even after argv quoting.
        var args = arguments
        if let index = args.firstIndex(of: "--tools"), args.indices.contains(index + 1), args[index + 1].isEmpty {
            args.replaceSubrange(index...(index + 1), with: ["--tools="])
        }
        process.arguments = args
        process.environment = ProcessInfo.processInfo.environment.filter {
            let key = $0.key.uppercased()
            return !key.hasPrefix("NOTCHSCRIBE_") && !["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "OPENAI_API_KEY"].contains(key)
        }
        if let apiKey { process.environment?["ANTHROPIC_API_KEY"] = apiKey }
        let stdin = try input.map { try FileHandle(forReadingFrom: $0) }
        defer { try? stdin?.close() }
        process.standardInput = stdin
        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        do { try process.run() }
        catch { throw ProjectIssue("Could not start the selected executable. Check its location and permissions.") }
        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + (timeout ?? 600), execute: deadline)
        defer { deadline.cancel() }
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard data.count <= 8 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        let lines = String(decoding: data, as: UTF8.self).components(separatedBy: .newlines)
        if process.terminationStatus != 0 && data.isEmpty {
            throw ProjectIssue("The selected assistant exited with code \(process.terminationStatus). Check its sign-in and configuration.")
        }
        return (process.terminationStatus, lines)
    }
}

struct WindowsNotes {
    let settings: Settings
    let tools: WindowsAgent
    let history: URL
    let processing: Processing
    private let files = FileManager.default

    init(data: URL, provider: String?, executable: String?, language: String?) {
        let env = ProcessInfo.processInfo.environment
        let path = executable.flatMap { value -> URL? in
            guard (value as NSString).isAbsolutePath, !value.isEmpty else { return nil }
            #if os(Windows)
            guard value.lowercased().hasSuffix(".exe") else { return nil }
            #endif
            return URL(fileURLWithPath: value)
        }
        tools = WindowsAgent(provider: provider, executable: path)
        processing = Processing(tools: tools, log: { _ in })
        history = data.appendingPathComponent("review.json")
        let shared = SharedSettings.load()
        var local = Settings.defaults
        local.recorderName = shared.name.isEmpty ? "You" : shared.name
        local.tasksFolder = shared.tasks.path
        local.vaultFolder = shared.notes.path
        local.noteLanguage = language == "it" ? "it" : "en"
        local.assistant = provider
        local.notionDataSource = env["NOTCHSCRIBE_NOTION_DATA_SOURCE"]
        local.notionDataSourceName = env["NOTCHSCRIBE_NOTION_NAME"] ?? "Notion"
        DesktopConfiguration.load(at: data).apply(to: &local)
        settings = local
    }

    struct Event: Encodable {
        let state, message: String
        init(_ state: String, _ message: String = "") {
            self.state = state
            self.message = message
        }
        init(_ state: String, value: some Encodable) throws {
            self.init(state, String(decoding: try JSONEncoder().encode(value), as: UTF8.self))
        }
    }

    func handle(_ action: String, folder: URL?, folders: [URL], text: String) async -> Event {
        let task = ["quickTask", "checkTasks"].contains(action)
        do {
            if task || ["draft", "suggest", "tasks"].contains(action) {
                guard let provider = tools.provider, ["claude", "api", "codex"].contains(provider), tools.executable != nil else {
                    throw ProjectIssue("Choose the signed-in assistant executable in Settings.")
                }
            }
            if action == "quickTask" {
                return try await Event("taskPrepared", value: processing.prepareTask(text, settings: settings, secret: tools))
            }
            if action == "checkTasks" {
                return try await Event("boardChecked", value: processing.checkDesktopBoard(folders, settings: settings, secret: tools))
            }
            guard let folder else { throw ProjectIssue("This recording is unavailable.") }
            let package = MeetingPackage(folder: folder)
            if let receipt = ReviewReceipt.load(package) { return try Event("published", value: receipt) }
            let approved = folder.appendingPathComponent("note.md")
            if files.fileExists(atPath: approved.path) {
                return try Event("approved", String(contentsOf: approved, encoding: .utf8))
            }
            if NoteDraft.hasDecision(in: package) || files.fileExists(atPath: folder.appendingPathComponent("desktop-note.json").path) {
                return Event("missing", "Already reviewed. Check the recording folder.")
            }
            if ["routes", "plan", "approve", "tasks", "suggest"].contains(action) {
                guard NoteDraft.load(from: package) != nil else { throw ProjectIssue("Reopen the draft before saving.") }
                let choice = try JSONDecoder().decode(ReviewChoice.self, from: Data(text.utf8))
                var client: NotionClient?
                if choice.usesNotion && action != "tasks" {
                    guard settings.notionDataSource?.isEmpty == false,
                          let token = ProcessInfo.processInfo.environment["NOTCHSCRIBE_NOTION_TOKEN"], !token.isEmpty else {
                        throw ProjectIssue("Connect a database in Settings → Notes.")
                    }
                    client = NotionClient(token: token)
                }
                let routes = ReviewRoutes(settings: settings, historyURL: history, client: client)
                switch action {
                case "approve":
                    return try await Event("published", value: routes.approve(in: package, choice: choice))
                case "plan":
                    return try await Event("planned", routes.plan(choice))
                case "tasks":
                    return try await Event("taskChoices", value: processing.reviewTasks(choice, settings: settings, secret: tools))
                case "suggest":
                    let catalog = try await routes.catalog(for: package, choice: choice)
                    return try await Event("suggested", value: processing.suggestRoute(choice, catalog: catalog, settings: settings, secret: tools))
                default:
                    return try await Event("routes", value: routes.catalog(for: package, choice: choice))
                }
            }
            if let draft = NoteDraft.load(from: package) { return Event("draft", draft.markdown) }
            if ["nota-bozza.md", "nota-bozza.json"].contains(where: {
                files.fileExists(atPath: folder.appendingPathComponent($0).path)
            }) { return Event("missing", "Incomplete draft. Check the recording folder.") }
            if action == "draft" {
                let draft = try await processing.reviewDraft(package, settings: settings, secret: tools)
                return Event("draft", draft.markdown)
            }
            return Event(TranscriptLine.reviewLines(from: package).isEmpty ? "empty" : "ready")
        } catch {
            let state = task ? "taskFailed" : action == "draft" ? "draftFailed" :
                action == "approve" ? "saveFailed" : action == "load" ? "missing" : "routeFailed"
            let fallback = task || ["draft", "suggest", "tasks"].contains(action)
                ? "Check the selected assistant, sign-in and connection, then try again."
                : "Check the destination and file permissions. Your edits are still here."
            return Event(state, (error as? ProjectIssue)?.errorDescription ?? (error as? NotionError)?.errorDescription ?? fallback)
        }
    }
}
