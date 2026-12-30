import ApplicationCore
import EngineCore
import Foundation

/// Discovery and launch are both platform-specific. API credentials are only
/// supplied in the environment of the child process that requested them.
package struct MacTools: ToolRunner {
    private let home: URL
    private let profileFile: URL

    private let pinnedCommand: ClaudeCommand?
    private let desktop: DesktopLauncher?

    package init(folders: UserFolders = .current, pinnedCommand: ClaudeCommand? = nil, desktop: DesktopLauncher? = nil) {
        self.desktop = desktop
        self.pinnedCommand = pinnedCommand
        home = folders.home
        profileFile = folders.support.appendingPathComponent("claude-profile")
    }

    /// Where Codex can be: the command for the terminal (its installer, Homebrew) and the copy inside the ChatGPT or
    /// Codex app, which is updated with the app.
    package var codexCandidates: [String] {
        [home.appendingPathComponent(".local/bin/codex").path, "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
         "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
         "/Applications/Codex.app/Contents/Resources/codex-cli/bin/codex", "/Applications/Codex.app/Contents/Resources/codex"]
    }

    /// The newest Codex on this Mac: an old copy left in the terminal can't use the newest models, while the model in
    /// ~/.codex/config.toml is shared by all the copies.
    package var codexURL: URL? {
        if let desktop { return desktop.provider == "codex" ? desktop.executable : nil }
        let found = codexCandidates.filter { FileManager.default.isExecutableFile(atPath: $0) }
        guard found.count > 1 else { return found.first.map { URL(fileURLWithPath: $0) } }
        return AssistantModels.newest(found.map { ($0, Self.codexVersion(at: $0)) }).map { URL(fileURLWithPath: $0) }
    }

    private static let versionLock = NSLock()
    nonisolated(unsafe) private static var versions: [String: (modified: Date, version: [Int])] = [:]

    /// `codex --version` of a copy, asked again only when the file changes (an update).
    private static func codexVersion(at path: String) -> [Int] {
        let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let modified = ((try? FileManager.default.attributesOfItem(atPath: real))?[.modificationDate] as? Date) ?? .distantPast
        versionLock.lock()
        defer { versionLock.unlock() }
        if let known = versions[real], known.modified == modified { return known.version }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: real)
        process.arguments = ["--version"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: stop)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        stop.cancel()
        let version = AssistantModels.version(String(decoding: data, as: UTF8.self))
        versions[real] = (modified, version)
        return version
    }

    /// The engine: the one inside the app (Contents/MacOS), or the command installed by hand (a build of the project)
    package var engineURL: URL? {
        if let bundled = bundledEngineURL, FileManager.default.isExecutableFile(atPath: bundled.path) { return bundled }
        return FileManager.default.isExecutableFile(atPath: engineCommandURL.path) ? engineCommandURL : nil
    }

    /// Inside the app, when it runs from its bundle
    package var bundledEngineURL: URL? {
        Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("notchscribe-engine")
    }

    /// The folder of the engine inside the app (Contents/MacOS, with only the app and the engine), when it is there:
    /// first in the PATH of the tools the app starts
    package var bundledEngineFolder: URL? {
        bundledEngineURL.flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0.deletingLastPathComponent() : nil }
    }

    /// The `notchscribe-engine` command the skills and the agents run: a link in ~/.local/bin
    package var engineCommandURL: URL { home.appendingPathComponent(".local/bin/notchscribe-engine") }

    package var claudeCommand: ClaudeCommand {
        if let desktop {
            switch desktop.provider {
            case "api": return .standard(desktop.executable)
            case "claude":
                return .profile(name: desktop.name ?? desktop.executable?.lastPathComponent ?? "Claude", executable: desktop.executable)
            default: return .standard(nil)
            }
        }
        if let pinnedCommand { return pinnedCommand }
        let files = FileManager.default
        do {
            // Only a missing preference enables normal discovery. An unreadable file,
            // broken link or bad profile name must not select the default account.
            let attributes = try files.attributesOfItem(atPath: profileFile.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  let name = try? String(contentsOf: profileFile, encoding: .utf8)
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                  name.range(of: #"^[a-zA-Z0-9_][a-zA-Z0-9._-]*$"#, options: .regularExpression) != nil
            else { return .invalidProfile }
            let url = home.appendingPathComponent(".local/bin").appendingPathComponent(name)
            var directory: ObjCBool = false
            let ready = files.fileExists(atPath: url.path, isDirectory: &directory)
                && !directory.boolValue && files.isExecutableFile(atPath: url.path)
            return .profile(name: name, executable: ready ? url : nil)
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            let candidates = ["/opt/homebrew/bin/claude", home.appendingPathComponent(".local/bin/claude").path,
                              "/usr/local/bin/claude"]
            return .standard(candidates.first(where: files.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) })
        } catch {
            return .invalidProfile
        }
    }

    /// The model in ~/.codex/config.toml, for costi.json.
    package var codexModel: String? {
        let directory = desktop?.configFolder.map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".codex")
        let config = (try? String(contentsOf: directory.appendingPathComponent("config.toml"), encoding: .utf8)) ?? ""
        guard let match = config.range(of: #"(?m)^model\s*=\s*"([^"]+)""#, options: .regularExpression) else { return nil }
        return config[match].split(separator: "\"").dropFirst().first.map(String.init)
    }

    /// The marketplace inside the app; nil when the app does not run from its bundle
    package var marketplace: URL? {
        Bundle.main.resourceURL.map { $0.appendingPathComponent("plugin") }
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    package var plugin: URL? { marketplace?.appendingPathComponent("notchscribe") }

    package var pythonURL: URL { URL(fileURLWithPath: "/usr/bin/python3") }

    /// Runs a tool and collects its output lines, passing each one to `onLine` as it arrives. `apiKey` is for
    /// `claude`: with it Claude Code is paid per use on the key's account; without it (also with a key left in the
    /// environment) it uses the subscription it is logged in with.
    package func execute(
        _ executable: URL, arguments: [String], in folder: URL, apiKey: String?, input: URL? = nil,
        timeout: TimeInterval?, priority: ToolPriority, onLine: @escaping (String) -> Void
    ) async throws -> (status: Int32, lines: [String]) {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = folder
        var environment = ProcessInfo.processInfo.environment
        // A token comes before the key in Claude Code: never one from the environment
        environment.removeValue(forKey: "ANTHROPIC_AUTH_TOKEN")
        environment["ANTHROPIC_API_KEY"] = apiKey
        // The key goes to Anthropic, never to another address left in the environment
        if apiKey != nil { environment.removeValue(forKey: "ANTHROPIC_BASE_URL") }
        // Apps started from the Dock do not get the shell PATH. The engine inside the app comes first: the skills'
        // scripts (the evening check's evidence.py, call.py, sessions.py) and the assistants run `notchscribe-engine`,
        // and the command in ~/.local/bin is optional
        let folders = (bundledEngineFolder.map { [$0.path] } ?? [])
            + ["/opt/homebrew/bin", home.appendingPathComponent(".local/bin").path, "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        environment["PATH"] = folders.joined(separator: ":")
        if let desktop, desktop.executable == executable {
            environment.removeValue(forKey: "OPENAI_API_KEY")
            try desktop.apply(to: &environment)
        }
        process.environment = environment
        // Pass long or private prompts via stdin, outside the process argument list.
        let handle = try input.map { try FileHandle(forReadingFrom: $0) }
        defer { try? handle?.close() }
        process.standardInput = handle ?? FileHandle.nullDevice
        switch priority {
        case .normal: process.qualityOfService = .default
        case .utility: process.qualityOfService = .utility
        case .background: process.qualityOfService = .background
        }
        return try await ToolOutput.run(process, timeout: timeout, onLine: onLine)
    }
}
