import Foundation

package enum ToolPriority: Sendable { case normal, utility, background }

/// A named launcher owns its sign-in. An absent or broken launcher must never
/// silently send a request to a different Claude account.
package enum ClaudeCommand: Sendable {
    case standard(URL?)
    case profile(name: String, executable: URL?)
    case invalidProfile

    package var executable: URL? {
        switch self {
        case .standard(let url), .profile(_, let url): url
        case .invalidProfile: nil
        }
    }

    package var usesProfile: Bool {
        if case .standard = self { return false }
        return true
    }

    package var title: String {
        switch self {
        case .standard: "Claude Code"
        case .profile(let name, _): "Claude Code · \(name)"
        case .invalidProfile: "Claude Code · invalid profile"
        }
    }

    package var login: String? {
        switch self {
        case .standard: "claude"
        case .profile(let name, _): "~/.local/bin/\(name) auth login"
        case .invalidProfile: nil
        }
    }
}

package protocol ToolRunner: Sendable {
    var claudeCommand: ClaudeCommand { get }
    var codexURL: URL? { get }
    var engineURL: URL? { get }
    var pythonURL: URL { get }
    var plugin: URL? { get }
    var codexModel: String? { get }

    func execute(
        _ executable: URL, arguments: [String], in folder: URL, apiKey: String?, input: URL?,
        timeout: TimeInterval?, priority: ToolPriority, onLine: @escaping (String) -> Void
    ) async throws -> (status: Int32, lines: [String])
}

extension ToolRunner {
    package func runTool(_ executable: URL, _ arguments: [String], timeout: TimeInterval) async throws
        -> (status: Int32, lines: [String])
    {
        try await execute(executable, arguments: arguments, in: FileManager.default.temporaryDirectory,
                          apiKey: nil, input: nil, timeout: timeout, priority: .normal, onLine: { _ in })
    }
}
