import EngineCore
import Foundation

package enum ProcessingError: LocalizedError {
    case missingTool(String)
    case failed(String, String)

    package var errorDescription: String? {
        switch self {
        case .missingTool(let name): return "Can't find \(name)"
        case .failed(let tool, let detail): return "\(tool) failed: \(detail)"
        }
    }
}

/// What the assistant reported after writing the note (saved as costi.json in the package).
struct NoteResult: Codable {
    var model: String?
    /// At list price: with the subscription nothing is billed, with the API key it is what the key's account pays
    var estimatedCostUSD: Double?
    var inputTokens: Int?
    var outputTokens: Int?
    var cacheReadTokens: Int?
    var durationSeconds: Double?
}

/// Who writes the notes and answers the panel's questions.
package enum Assistant: String {
    /// Claude Code with the Claude subscription
    case claude
    /// Claude Code with the Anthropic API key in the keychain (AnthropicKey): the same model, paid per use
    case claudeAPI = "api"
    /// Codex with the ChatGPT account: when Claude cannot be used (for example when an organization's subscription
    /// does not cover Claude Code)
    case codex

    package var name: String {
        switch self {
        case .claude: "Claude"
        case .claudeAPI: "Claude (API key)"
        case .codex: "Codex"
        }
    }
}

/// After the recording: the engine and the assistant run as separate processes that exit when done,
/// so their memory is gone as soon as the note is written.
package final class Processing {
    let tools: any ToolRunner
    let log: (String) -> Void
    private let lock = NSLock()
    private var claudeRefused = false

    package init(tools: any ToolRunner, log: @escaping (String) -> Void) {
        self.tools = tools
        self.log = log
    }

    private func run(
        _ executable: URL, arguments: [String], in folder: URL, apiKey: String? = nil, input: URL? = nil,
        timeout: TimeInterval? = nil, priority: ToolPriority = .normal, onLine: @escaping (String) -> Void
    ) async throws -> (status: Int32, lines: [String]) {
        try await tools.execute(executable, arguments: arguments, in: folder, apiKey: apiKey, input: input,
                                timeout: timeout, priority: priority, onLine: onLine)
    }

    /// The assistant the next call will use, for the panel's words. `setting`: "claude", "api", "codex" or nil
    /// (Claude, then Codex if Claude cannot be used).
    package func assistant(for setting: String?) -> Assistant {
        if let setting, let chosen = Assistant(rawValue: setting) { return chosen }
        return lock.withLock { claudeRefused } ? .codex : .claude
    }

    /// The key for `.claudeAPI`, from the keychain; nil for the others (Claude uses the subscription).
    package var claudeCommand: ClaudeCommand { tools.claudeCommand }

    func claudeExecutable(apiKey: String?) throws -> URL {
        let command = claudeCommand
        guard let url = command.executable else {
            throw ProcessingError.missingTool(command.usesProfile ? "the configured Claude profile" : "the claude command")
        }
        if command.usesProfile, apiKey != nil {
            throw ProcessingError.failed("Claude", "the configured profile uses its own sign-in. Choose the subscription.")
        }
        return url
    }

    func apiKey(for assistant: Assistant, in secret: any SecretStore) throws -> String? {
        guard assistant == .claudeAPI else { return nil }
        guard let key = secret.read() else {
            throw ProcessingError.missingTool("the Anthropic API key (Settings › Assistant)")
        }
        return key
    }

    /// Claude first; Codex when Claude cannot be used at all: not installed, logged out, or its access turned off.
    /// Any other failure (a timeout, a bad answer) is reported as it is, not retried elsewhere.
    private func withAssistant<T>(_ setting: String?, _ work: (Assistant) async throws -> T) async throws -> T {
        let first = assistant(for: setting)
        do {
            return try await work(first)
        } catch let error where first == .claude && setting == nil && !Task.isCancelled && cannotUseClaude(error) {
            lock.withLock { claudeRefused = true }
            log("Claude cannot be used (\(error.localizedDescription)): switching to Codex")
            return try await work(.codex)
        }
    }

    private func cannotUseClaude(_ error: Error) -> Bool {
        if case ProcessingError.missingTool = error { return true }
        let text = error.localizedDescription.lowercased()
        return ["subscription access", "not logged in", "/login", "authentication", "unauthorized", "oauth",
                "invalid api key", "credit balance", "401", "403"].contains { text.contains($0) }
    }

    /// Transcribes the package; `progress` receives the engine's step lines ("✓ Trascrizione…").
    package func runEngine(
        _ package: MeetingPackage, priority: ToolPriority = .normal, replace: Bool = true, progress: @escaping (String) -> Void
    ) async throws {
        guard let engineURL = tools.engineURL else {
            throw ProcessingError.missingTool("notchscribe-engine")
        }
        let output = try await run(
            engineURL, arguments: [package.folder.path] + (replace ? ["--force"] : []), in: package.folder, priority: priority
        ) { line in
            // The engine rewrites "… step" as "✓ step" on the same line; FluidAudio adds its own timing lines
            if let last = line.split(separator: "\r").last, !last.contains("[Profiling]") { progress(String(last)) }
        }
        guard output.status == 0 else {
            let readable = output.lines.flatMap { $0.split(separator: "\r") }.map(String.init)
                .filter { !$0.contains("[Profiling]") && !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            // The engine's "Error: …" line ("Errore: …" in the engines before the English one)
            let reason = readable.last { $0.hasPrefix("Error:") || $0.hasPrefix("Errore:") }
                .map { line in String(line.drop { $0 != ":" }.dropFirst()) }
                ?? readable.last ?? "code \(output.status)"
            throw ProcessingError.failed("The engine", reason.trimmingCharacters(in: .whitespaces))
        }
    }

    /// Asks Claude Code (or Codex), with the app's own skill "note", for a draft of the Obsidian note and where it should
    /// go, with up to two other folders. Nothing is written in the vault: the draft stays in the recording folder
    /// until the user approves it.
    package func draftNote(
        _ package: MeetingPackage, info: MeetingInfo, context: NoteContext, assistant setting: String?,
        secret: any SecretStore, notifications: any NotificationService, model: String = "sonnet"
    ) async throws -> NoteDraft {
        // The skill travels with the app: without it (a build run outside Notchscribe.app) there is nothing to follow
        guard let skill = tools.plugin?.appendingPathComponent("skills/note/SKILL.md"), FileManager.default.fileExists(atPath: skill.path) else {
            throw ProcessingError.missingTool("the note skill inside the app (plugin/notchscribe): start notchscribe from Notchscribe.app")
        }
        let prompt = notePrompt(package, info: info, context: context)
        let started = Date()
        let (used, reported) = try await withAssistant(setting) { assistant in
            switch assistant {
            case .claude, .claudeAPI:
                let key = try apiKey(for: assistant, in: secret)
                return (
                    assistant,
                    try await draftWithClaude(prompt, package: package, notes: info.example == true ? nil : context.notes.path,
                                              model: model, apiKey: key)
                )
            case .codex:
                return (assistant, try await draftWithCodex(prompt, package: package, notifications: notifications,
                                                           example: info.example == true))
            }
        }
        var result = reported
        result.durationSeconds = result.durationSeconds ?? Date().timeIntervalSince(started)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(result).write(to: package.folder.appendingPathComponent("costi.json"))
        let paid = used == .claudeAPI ? result.estimatedCostUSD.map { String(format: ", cost $%.2f on the API key", $0) } : nil
        log("draft written by \(used.name) in \(Int(result.durationSeconds ?? 0)) s\(paid ?? "")")
        guard let written = NoteDraft.load(from: package) else {
            throw ProcessingError.failed(used.name, "did not leave the draft (nota-bozza.md and nota-bozza.json)")
        }
        // Paths kept inside the notes folder, pictures embedded by name
        var draft = written.normalized()
        if info.example == true {
            // Trial output cannot redirect the save to another notes root or propose closing a real task.
            draft.root = nil
            draft.closes = []
        } else if context.destination == .notion {
            draft = draft.forNotion(available: context.notionProjects, map: ProjectMap(projects: context.projects))
        }
        // The tasks it may close are numbered by this board: another board's TASK-1 is another task
        draft.board = context.board
        do {
            try draft.write(in: package)
        } catch {
            // The plan left by the assistant has no board (nor the cleaned paths): loaded after a restart, its tasks to
            // close would be taken as of any board. Taken away, the draft fails and is written again on retry
            try? FileManager.default.removeItem(at: package.folder.appendingPathComponent("nota-bozza.json"))
            throw ProcessingError.failed("notchscribe", "can't save the draft in the recording folder: \(error.localizedDescription)")
        }
        return draft
    }

    /// The app's own skill, from the plugin inside the app ("notchscribe:note" for Claude, which loads the plugin for
    /// that one run; `draftNote` stops first when the plugin is missing).
    let noteSkillName = "notchscribe:note"

    /// `apiKey`: paid on the key's account; nil: the subscription Claude Code is logged in with.
    private func draftWithClaude(
        _ prompt: String, package: MeetingPackage, notes: String?, model: String, apiKey: String?
    ) async throws -> NoteResult {
        let claude = try claudeExecutable(apiKey: apiKey)
        var arguments = [
            "-p", prompt, "--output-format", "json", "--model", model, "--max-turns", "40",
            "--permission-mode", "acceptEdits", "--add-dir", package.folder.path,
        ]
        if let notes {
            // The notes are readable for context, never writable from here ("//" marks an absolute path;
            // Edit rules cover every file-writing tool)
            arguments += ["--allowedTools", "Read,Write,Edit,Glob,Grep,Skill,Bash(ls:*),Bash(find:*)",
                          "--disallowedTools", "Edit(/\(notes)/**)"]
            if let plugin = tools.plugin { arguments += ["--plugin-dir", plugin.path] }
            if FileManager.default.fileExists(atPath: notes) { arguments += ["--add-dir", notes] }
        } else {
            arguments += ["--tools", "Read,Write", "--allowedTools", "Read,Write"]
        }
        let json = try await runClaude(claude, arguments: arguments, in: package.folder, model: model, apiKey: apiKey)
        let usage = json["usage"] as? [String: Any]
        return NoteResult(
            model: (json["modelUsage"] as? [String: Any])?.keys.sorted().first,
            estimatedCostUSD: json["total_cost_usd"] as? Double, inputTokens: usage?["input_tokens"] as? Int,
            outputTokens: usage?["output_tokens"] as? Int, cacheReadTokens: usage?["cache_read_input_tokens"] as? Int,
            durationSeconds: (json["duration_ms"] as? Double).map { $0 / 1000 })
    }

    /// Codex in the recording folder: it reads anywhere (the vault, the skill) and writes only there. Its own
    /// model (config.toml), with a medium effort: the "xhigh" of the config took far too long for a note.
    private func draftWithCodex(
        _ prompt: String, package: MeetingPackage, notifications: any NotificationService, example: Bool
    ) async throws -> NoteResult {
        guard let skill = tools.plugin?.appendingPathComponent("skills/note/SKILL.md").path else { throw ProcessingError.missingTool("the note skill inside the app") }
        let instructions = example ? prompt : prompt + """

            The skill \(noteSkillName) is the file \(skill): read it first of all and follow it. You may read anywhere, \
            but write only the two files in the recording's folder.
            """
        let run = try await runCodex(instructions, in: package.folder, writable: true, effort: "medium", timeout: 1800)
        if let configured = tools.codexModel, let used = run.model, used != configured {
            await tellModelReplaced(notifications, configured: configured, used: used, folder: package.folder)
        }
        return NoteResult(
            model: "codex \(run.model ?? "")".trimmingCharacters(in: .whitespaces), estimatedCostUSD: nil,
            inputTokens: run.input, outputTokens: run.output, cacheReadTokens: run.cached, durationSeconds: nil)
    }

    /// `codex exec`, without approvals and without keeping the session on disk (it holds the call's words).
    /// Read-only, or writing only in `folder`. Returns its last message, the tokens it used and the model (nil: Codex's
    /// default). The model of config.toml is replaced when this copy of Codex can't use it, and a model refused by
    /// the server is replaced by the next one: a model that doesn't work never stops the work.
    func runCodex(_ prompt: String, in folder: URL, writable: Bool, effort: String, timeout: TimeInterval, input: URL? = nil, allowRetry: Bool = true)
        async throws -> (answer: String, input: Int?, output: Int?, cached: Int?, model: String?)
    {
        guard let codex = tools.codexURL else { throw ProcessingError.missingTool("the codex command") }
        let configured = tools.codexModel
        var failed = Set<String>()
        var model = await codexModelToUse(codex, configured: configured, failed: failed)
        while true {
            let output = try await run(
                codex,
                arguments: [
                    "exec", "--json", "--skip-git-repo-check", "--ephemeral", "-s", writable ? "workspace-write" : "read-only",
                    "-C", folder.path, "-c", "approval_policy=\"never\"", "-c", "model_reasoning_effort=\"\(effort)\"",
                ] + (model.map { ["-m", $0] } ?? []) + [prompt],
                in: folder, input: input, timeout: timeout
            ) { _ in }
            var answer = ""
            var failure: String?
            var usage: [String: Any]?
            for line in output.lines {
                guard let event = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { continue }
                switch event["type"] as? String {
                case "item.completed":
                    if let item = event["item"] as? [String: Any], item["type"] as? String == "agent_message",
                       let text = item["text"] as? String { answer = text }
                case "turn.completed": usage = event["usage"] as? [String: Any]
                case "turn.failed": failure = ((event["error"] as? [String: Any])?["message"] as? String) ?? "turn failed"
                case "error": failure = event["message"] as? String ?? failure
                default: break
                }
            }
            if output.status == 0, failure == nil {
                return (answer, usage?["input_tokens"] as? Int, usage?["output_tokens"] as? Int,
                        usage?["cached_input_tokens"] as? Int, model ?? configured)
            }
            let message = output.status == 15 ? "did not finish in \(Int(timeout)) seconds" : failure ?? output.lines.last ?? "code \(output.status)"
            // The model was refused: again with the best one this copy shows, at most twice
            if allowRetry, output.status != 15, failed.count < 2, AssistantModels.isModelProblem(message) {
                failed.insert(model ?? configured ?? "")
                if let next = await codexModelToUse(codex, configured: configured, failed: failed), next != model {
                    log("Codex refused \(model ?? configured ?? "its default model"): trying again with \(next)")
                    model = next
                    continue
                }
            }
            throw ProcessingError.failed("Codex", message)
        }
    }

    /// The model to pass to Codex (nil: its own, from config.toml), from this copy's catalog (`codex debug models`).
    private func codexModelToUse(_ codex: URL, configured: String?, failed: Set<String>) async -> String? {
        guard configured != nil || !failed.isEmpty else { return nil }
        guard let output = try? await run(
            codex, arguments: ["debug", "models"], in: FileManager.default.temporaryDirectory, timeout: 30, onLine: { _ in }),
            output.status == 0
        else { return nil }
        let catalog = AssistantModels.codexCatalog(Data(output.lines.joined(separator: "\n").utf8))
        let replacement = AssistantModels.codexReplacement(for: configured, in: catalog, failed: failed)
        if let replacement, failed.isEmpty, let configured {
            log("Codex at \(codex.path) doesn't have \(configured) (from ~/.codex/config.toml): using \(replacement)")
        }
        return replacement
    }

    /// Models already told about in this session: one notification per model
    @MainActor private var toldReplaced = Set<String>()

    /// The note was written with another model than the one chosen in Codex: said once, with what to do.
    private func tellModelReplaced(
        _ notifications: any NotificationService, configured: String, used: String, folder: URL
    ) async {
        await MainActor.run {
            guard self.toldReplaced.insert(configured).inserted else { return }
            notifications.post(
                title: "Codex used another model",
                body: "This copy of Codex can't use \(configured), so the note was written with \(used). "
                    + "To use \(configured), update Codex (in Terminal: codex update).",
                folder: folder)
        }
    }

    /// Claude Code's arguments without "--model": its own default model.
    private func droppingModel(_ arguments: [String]) -> [String] {
        var result: [String] = []
        var skip = false
        for argument in arguments {
            if skip { skip = false; continue }
            if argument == "--model" { skip = true; continue }
            result.append(argument)
        }
        return result
    }

    /// Teaches the voice library the voices named by hand in the package's transcript; returns the engine's verdict
    /// ("Voice library: learned …" or "No voices learned"; Italian from the engines before the English one).
    package func learnVoices(_ package: MeetingPackage) async throws -> String {
        guard let engineURL = tools.engineURL else {
            throw ProcessingError.missingTool("notchscribe-engine")
        }
        let transcript = package.folder.appendingPathComponent("transcript.md")
        // Nobody waits for it: on the efficiency cores, so the fans stay quiet
        let output = try await run(
            engineURL, arguments: ["voices", "--learn", package.folder.path, "--from", transcript.path], in: package.folder,
            priority: .background
        ) { _ in }
        let lines = output.lines.flatMap { $0.split(separator: "\r") }.map(String.init)
        guard output.status == 0 else {
            throw ProcessingError.failed("The engine", lines.last { !$0.contains("[Profiling]") } ?? "code \(output.status)")
        }
        let verdicts = ["Voice library", "No voice", "Archivio delle voci", "Nessuna voce"]
        return lines.last { line in verdicts.contains { line.hasPrefix($0) } } ?? "No voices learned"
    }

    /// What happened between two days (yyyy-MM-dd), for the evening check of the board: `evidence.py` of the skill
    /// tasks inside the app (calls and documents, work with Claude Code and Codex, commits), as one text.
    package func boardEvidence(from: String, to: String) async throws -> String {
        guard let script = tools.plugin?.appendingPathComponent("skills/tasks/evidence.py"),
              FileManager.default.fileExists(atPath: script.path)
        else { throw ProcessingError.missingTool("evidence.py, inside the app") }
        let output = try await run(
            tools.pythonURL, arguments: [script.path, "--from", from, "--to", to],
            in: FileManager.default.temporaryDirectory, timeout: 600, priority: .utility
        ) { _ in }
        guard output.status == 0 else {
            throw ProcessingError.failed("Collecting the evidence", output.lines.last ?? "code \(output.status)")
        }
        return output.lines.joined(separator: "\n")
    }

    /// A short question without tools, answered with its text: Claude (a fast model by default) or, when Claude
    /// cannot be used, Codex (a low effort, given twice the time: it starts more slowly). Stops after the timeout
    /// rather than leaving the panel waiting.
    package func ask(
        _ prompt: String, secret: any SecretStore, model: String = "haiku", timeout: TimeInterval = 60,
        assistant setting: String?
    ) async throws -> String {
        try await withAssistant(setting) { assistant in
            switch assistant {
            case .claude, .claudeAPI:
                return try await askClaude(prompt, model: model, timeout: timeout, apiKey: apiKey(for: assistant, in: secret))
            case .codex:
                return try await runCodex(
                    prompt, in: FileManager.default.temporaryDirectory, writable: false,
                    effort: model == "haiku" ? "low" : "medium", timeout: timeout * 2).answer
            }
        }
    }

    package func askClaude(_ prompt: String, model: String, timeout: TimeInterval?, apiKey: String?) async throws -> String {
        let claude = try claudeExecutable(apiKey: apiKey)
        let arguments = ["-p", prompt, "--output-format", "json", "--model", model, "--max-turns", "1"]
        let json = try await runClaude(
            claude, arguments: arguments, in: FileManager.default.temporaryDirectory, model: model, apiKey: apiKey, timeout: timeout)
        guard let result = json["result"] as? String else { throw ProcessingError.failed("Claude", "missing result") }
        return result
    }

    /// Retry a refused model once with Claude Code's default, keeping the caller's permissions.
    func runClaude(
        _ claude: URL, arguments: [String], in folder: URL, model: String, apiKey: String?, timeout: TimeInterval? = nil, input: URL? = nil, allowRetry: Bool = true
    ) async throws -> [String: Any] {
        var args = arguments
        while true {
            let output = try await run(claude, arguments: args, in: folder, apiKey: apiKey, input: input, timeout: timeout) { _ in }
            if output.status == 15, let timeout {
                throw ProcessingError.failed("Claude", "did not answer in \(Int(timeout)) seconds")
            }
            let data = Data(output.lines.joined(separator: "\n").utf8)
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if output.status == 0, let json, json["is_error"] as? Bool != true { return json }
            let message = (json?["result"] as? String) ?? output.lines.last ?? "code \(output.status)"
            guard allowRetry, args.contains("--model"), AssistantModels.isModelProblem(message) else {
                throw ProcessingError.failed("Claude", message)
            }
            log("Claude can't use the model \(model): trying again with Claude Code's default model")
            args = droppingModel(args)
        }
    }

    /// For the settings window: whether Claude Code is installed and who it is logged in as.
    package func claudeStatus() async -> String { claudeDescription(await claudeState()) }

    package func claudeDescription(_ state: ToolState) -> String {
        let command = claudeCommand
        if state == .missing && command.usesProfile { return "Check the claude-profile file and its launcher in ~/.local/bin" }
        return state.description(login: command.usesProfile ? command.login ?? "" : "claude, then /login")
    }

    /// For the settings window: whether Codex is installed and logged in.
    package func codexStatus() async -> String { (await codexState()).description(login: "codex login") }

    /// An assistant on this Mac: there or not, logged in or not.
    package enum ToolState: Equatable {
        case missing
        case loggedOut
        /// Logged in: who, when it says so ("user@example.com, Contoso · team subscription")
        case ready(String)
        case unknown

        package func description(login: String) -> String {
            switch self {
            case .missing: "not installed"
            case .loggedOut: "installed, not signed in (in Terminal: \(login))"
            case .ready(let who): who.isEmpty ? "signed in" : "signed in as \(who)"
            case .unknown: "installed, status unknown"
            }
        }

        package var isReady: Bool { if case .ready = self { true } else { false } }
    }

    package func claudeState() async -> ToolState {
        guard let claude = claudeCommand.executable else { return .missing }
        guard let output = try? await run(claude, arguments: ["auth", "status"], in: FileManager.default.temporaryDirectory, timeout: 20, onLine: { _ in }),
              let json = (try? JSONSerialization.jsonObject(with: Data(output.lines.joined(separator: "\n").utf8))) as? [String: Any]
        else { return .unknown }
        guard json["loggedIn"] as? Bool == true else { return .loggedOut }
        let plan = (json["subscriptionType"] as? String).map { " · \($0) subscription" } ?? ""
        let org = (json["orgName"] as? String).map { ", \($0)" } ?? ""
        return .ready("\(json["email"] as? String ?? "?")\(org)\(plan)")
    }

    package func codexState() async -> ToolState {
        guard let codex = tools.codexURL else { return .missing }
        guard let output = try? await run(codex, arguments: ["login", "status"], in: FileManager.default.temporaryDirectory, timeout: 20, onLine: { _ in })
        else { return .unknown }
        // It answers on the error output, which is read only on a failure: the exit code says it all
        return output.status == 0 ? .ready("") : .loggedOut
    }

}
