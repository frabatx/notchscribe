import ApplicationCore
import EngineMac
import Foundation

/// The app's skills ("meetings" for search, "note" for drafts, "tasks" for the board), a plugin inside the app that Claude Code and
/// Codex both read (Resources/plugin, a local marketplace). The app writes the notes with this copy, so app and skills
/// never drift apart; the settings window installs it in the assistants for the user's own sessions.
enum SkillPackage {
    static let id = "notchscribe@notchscribe"

    private static let tools = MacTools()
    static var marketplace: URL? { tools.marketplace }
    static var plugin: URL? { tools.plugin }

    /// The version inside the app (it grows with every change of the skills)
    static var version: String? {
        guard let manifest = plugin?.appendingPathComponent(".claude-plugin/plugin.json"),
              let json = (try? Data(contentsOf: manifest)).flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        else { return nil }
        return json["version"] as? String
    }

    enum Tool: CaseIterable {
        case claude, codex

        var name: String { self == .claude ? "Claude Code" : "Codex" }
        var executable: URL? { self == .claude ? tools.claudeCommand.executable : tools.codexURL }
    }

    enum State: Equatable {
        /// The assistant is not on this Mac
        case noTool
        case notInstalled
        case installed(String)
        /// Could not be read
        case unknown(String)
    }

    /// Whether the package is installed in the assistant, and which version.
    static func state(of tool: Tool) async -> State {
        guard let executable = tool.executable else { return .noTool }
        // `codex plugin list` asks its marketplaces on the network (more than a minute here): its own files say it
        if tool == .codex { return codexState() }
        guard let output = try? await tools.runTool(executable, ["plugin", "list", "--json"], timeout: 30),
              output.status == 0
        else {
            return .unknown("could not read the plugins of \(tool.name)")
        }
        let json = (try? JSONSerialization.jsonObject(with: Data(output.lines.joined(separator: "\n").utf8)))
        guard let plugins = json as? [[String: Any]] else { return .unknown("unclear answer from \(tool.name)") }
        guard let found = plugins.first(where: { $0["id"] as? String == id }),
              // Turned off in the assistant: its sessions do not see the skills
              found["enabled"] as? Bool != false
        else { return .notInstalled }
        return .installed(found["version"] as? String ?? "?")
    }

    /// Codex keeps the installed plugins in its config.toml (`[plugins."id"]`, with `enabled = false` when turned
    /// off) and their files, one folder per version, in plugins/cache/<marketplace>/<plugin>/. Turned off, or with
    /// no complete copy in the cache, its sessions do not see the skills: not installed.
    private static func codexState() -> State {
        let home = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        let config = (try? String(contentsOf: home.appendingPathComponent("config.toml"), encoding: .utf8)) ?? ""
        guard codexEnabled(config) == true else { return .notInstalled }
        let parts = id.split(separator: "@").map(String.init)
        let cache = home.appendingPathComponent("plugins/cache/\(parts.last ?? "")/\(parts.first ?? "")")
        let versions = (try? FileManager.default.contentsOfDirectory(
            at: cache, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        let folders = versions.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true && isCompleteCodexCopy($0)
        }
        let newest = folders.max {
            let date = { (url: URL) in (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
            return date($0) < date($1)
        }
        guard let newest else { return .notInstalled }
        return .installed(newest.lastPathComponent)
    }

    /// A version folder of Codex's cache its sessions can use: the plugin's manifest and at least one skill in it, as
    /// `codex plugin add` copies them. An empty or half-copied folder is not an installation.
    private static func isCompleteCodexCopy(_ folder: URL) -> Bool {
        let manager = FileManager.default
        guard manager.fileExists(atPath: folder.appendingPathComponent(".codex-plugin/plugin.json").path) else { return false }
        let skills = folder.appendingPathComponent("skills")
        let names = (try? manager.contentsOfDirectory(atPath: skills.path)) ?? []
        return names.contains { manager.fileExists(atPath: skills.appendingPathComponent($0).appendingPathComponent("SKILL.md").path) }
    }

    /// The package in Codex's config.toml: nil without its section, false with `enabled = false` in it.
    static func codexEnabled(_ config: String) -> Bool? {
        var inSection = false
        var found = false
        for raw in config.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                inSection = line == "[plugins.\"\(id)\"]"
                found = found || inSection
            } else if inSection, line.replacingOccurrences(of: " ", with: "").hasPrefix("enabled=false") {
                return false
            }
        }
        return found ? true : nil
    }

    /// An installed version as new as the one inside the app ("1.10.0" after "1.9.0"); one that cannot be read
    /// ("?") is not. Without the app's own version (not running from its bundle) any installed one is.
    static func isCurrent(_ installed: String, bundled: String? = version) -> Bool {
        guard let bundled else { return true }
        guard installed.first?.isNumber == true else { return false }
        return installed.compare(bundled, options: .numeric) != .orderedAscending
    }

    /// Installed, turned on and as new as the app's copy: the guide's check mark
    static func isReady(_ state: State?) -> Bool {
        if case .installed(let installed) = state { return isCurrent(installed) }
        return false
    }

    /// Installs or updates it from the app's copy. The same steps for a first install, an update and an app that moved:
    /// the marketplace is pointed at this app again, then the plugin is (re)installed from it.
    static func install(on tool: Tool) async throws {
        guard let executable = tool.executable else { throw ProcessingError.missingTool(tool.name) }
        guard let marketplace else { throw ProcessingError.failed("notchscribe", "the skills are not inside the app") }
        _ = try? await tools.runTool(executable, ["plugin", "marketplace", "remove", "notchscribe"], timeout: 60)
        try await step(executable, tool, ["plugin", "marketplace", "add", marketplace.path])
        switch tool {
        case .claude:
            try await step(executable, tool, ["plugin", "install", id])
            try await step(executable, tool, ["plugin", "update", id])
            // Installed before and turned off: on again (it says so when it is on already)
            _ = try? await tools.runTool(executable, ["plugin", "enable", id], timeout: 60)
        case .codex:
            try await step(executable, tool, ["plugin", "add", id])
        }
        AppLog.write("skills: package \(version ?? "?") installed in \(tool.name)")
    }

    static func remove(from tool: Tool) async throws {
        guard let executable = tool.executable else { throw ProcessingError.missingTool(tool.name) }
        try await step(executable, tool, tool == .claude ? ["plugin", "uninstall", id] : ["plugin", "remove", id])
        _ = try? await tools.runTool(executable, ["plugin", "marketplace", "remove", "notchscribe"], timeout: 60)
        AppLog.write("skills: package removed from \(tool.name)")
    }

    private static func step(_ executable: URL, _ tool: Tool, _ arguments: [String]) async throws {
        let output = try await tools.runTool(executable, arguments, timeout: 120)
        guard output.status == 0 else {
            throw ProcessingError.failed(tool.name, output.lines.last ?? "code \(output.status)")
        }
    }
}

/// What the agents need besides the skills: the `notchscribe-engine` command (the skills run it) and the MCP
/// server that lets them follow the call being recorded.
extension SkillPackage {
    enum Command: Equatable {
        /// There, runnable: where it points
        case ready(String)
        case missing
        /// Something else is at that path (not a runnable file): left alone
        case blocked
    }

    static var command: Command {
        let path = tools.engineCommandURL.path
        if FileManager.default.isExecutableFile(atPath: path) {
            let target = (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) ?? path
            return .ready(target)
        }
        // A dangling link or another file: not replaced
        return (try? FileManager.default.attributesOfItem(atPath: path)) == nil ? .missing : .blocked
    }

    /// Links ~/.local/bin/notchscribe-engine to the engine inside the app. Never over something already there.
    static func installCommand() throws {
        guard command == .missing else { return }
        guard let engine = tools.bundledEngineURL, FileManager.default.isExecutableFile(atPath: engine.path) else {
            throw ProcessingError.failed("notchscribe", "the engine is not inside the app")
        }
        let link = tools.engineCommandURL
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: engine)
        AppLog.write("notchscribe-engine command installed: \(link.path) → \(engine.path)")
    }

    /// The command the MCP server is started with: the installed command (it survives the app moving), else the
    /// engine inside the app.
    private static var serverCommand: String? {
        if case .ready = command { return tools.engineCommandURL.path }
        return tools.bundledEngineURL.flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0.path : nil }
    }

    /// Whether the assistant has the server "notchscribe"; nil when it cannot be asked.
    static func callServer(in tool: Tool) async -> Bool? {
        guard let executable = tool.executable,
              let output = try? await tools.runTool(executable, ["mcp", "get", "notchscribe"], timeout: 30)
        else { return nil }
        return output.status == 0
    }

    /// Adds the server "notchscribe" to the assistant (for all your projects), when it has none.
    static func addCallServer(to tool: Tool) async throws {
        guard let executable = tool.executable else { throw ProcessingError.missingTool(tool.name) }
        guard await callServer(in: tool) != true else { return }
        guard let server = serverCommand else { throw ProcessingError.failed("notchscribe", "the engine is missing") }
        let arguments = tool == .claude
            ? ["mcp", "add", "--scope", "user", "notchscribe", "--", server, "mcp"]
            : ["mcp", "add", "notchscribe", "--", server, "mcp"]
        let output = try await tools.runTool(executable, arguments, timeout: 60)
        guard output.status == 0 else { throw ProcessingError.failed(tool.name, output.lines.last ?? "code \(output.status)") }
        AppLog.write("call connection (MCP) added in \(tool.name)")
    }
}
