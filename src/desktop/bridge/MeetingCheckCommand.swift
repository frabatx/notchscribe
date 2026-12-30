import ApplicationCore
import EngineCore
import Foundation
#if canImport(EngineMac)
import EngineMac
#endif

/// Separate from normal agent requests. The temporary library is created by the
/// shared engine and can never point at a real vault or Notion database.
struct MeetingCheckCommand: Decodable {
    let provider: String
    let executable, configFolder: String?
    let plain: Bool
    let model: String?

    func perform() async throws -> String {
        if provider == "local" { return try await MeetingCheck.run(plain: plain, ask: nil) }
        guard ["claude", "codex"].contains(provider), let executable, !executable.isEmpty else {
            throw ProjectIssue("Select an installed assistant first.")
        }
        #if canImport(EngineMac)
        let launcher = DesktopLauncher(provider: provider, executable: executable, configFolder: configFolder)
        guard let url = launcher.executable, FileManager.default.isExecutableFile(atPath: url.path) else {
            throw ProjectIssue("Choose an installed launcher first.")
        }
        let processing = Processing(tools: MacTools(desktop: launcher), log: { _ in })
        #else
        let selected = WindowsNotes(data: DesktopConfiguration.directory, provider: provider, executable: executable, language: nil, configFolder: configFolder)
        guard selected.tools.executable != nil else { throw ProjectIssue("Choose the signed-in executable.") }
        let processing = selected.processing
        #endif
        var settings = Settings.defaults
        settings.assistant = provider
        settings.noteModel = model == "opus" ? "opus" : "sonnet"
        return try await MeetingCheck.run(plain: plain) { prompt in
            try await processing.reviewAnswer(prompt, settings: settings, secret: NoKey(), timeout: 75, allowRetry: false)
        }
    }

    // Always use the selected CLI's own login. No Keychain or Notion access.
    private struct NoKey: SecretStore {
        var exists: Bool { false }
        func read() -> String? { nil }
        func save(_ value: String) throws { throw CocoaError(.fileWriteNoPermission) }
        func remove() throws { throw CocoaError(.fileWriteNoPermission) }
    }

    static func run(_ input: Data) async -> Data {
        let result: [String: String]
        do { result = ["message": try await JSONDecoder().decode(Self.self, from: input).perform()] }
        catch { result = ["error": (error as? ProjectIssue)?.errorDescription ?? "Search test failed. Check sign-in and retry."] }
        return (try? JSONEncoder().encode(result)) ?? Data()
    }
}
