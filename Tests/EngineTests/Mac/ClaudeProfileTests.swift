import ApplicationCore
import EngineCore
import EngineMac
import Foundation
import Testing

@Suite struct ClaudeProfileTests {
    @Test func profileHandlesSignInQuestionsAndConnections() async throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let folders = space.folders()
        let tools = MacTools(folders: folders)
        let file = folders.support.appendingPathComponent("claude-profile")
        let launcher = folders.location("~/.local/bin/claude-example")
        try FileManager.default.createDirectory(at: folders.support, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: launcher.deletingLastPathComponent(), withIntermediateDirectories: true)
        #expect(!tools.claudeCommand.usesProfile)
        try "claude-example\n".write(to: file, atomically: true, encoding: .utf8)
        let script = """
            #!/bin/sh
            case "$1" in
                auth) echo '{"loggedIn":false}'; exit 1 ;;
                plugin|mcp) echo "$1" ;;
                -p) echo '{"result":"profile reply"}' ;;
                *) exit 2 ;;
            esac
            """
        try script.write(to: launcher, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: launcher.path)
        let command = tools.claudeCommand
        try #require(command.executable == launcher)
        #expect(command.usesProfile)
        #expect(command.title.contains("claude-example"))
        let processing = Processing(tools: tools, log: { _ in })
        #expect(await processing.claudeState() == .loggedOut)
        #expect(await processing.claudeStatus().contains("claude-example auth login"))
        let answer = try await processing.askClaude("sample", model: "sample", timeout: 5, apiKey: nil)
        #expect(answer == "profile reply")
        for args in [["plugin", "list", "--json"], ["mcp", "get", "notchscribe"]] {
            let url = try #require(tools.claudeCommand.executable)
            let result = try await tools.runTool(url, args, timeout: 5)
            #expect(result.lines == [args[0]])
        }
        await #expect(throws: ProcessingError.self) {
            _ = try await processing.askClaude("sample", model: "sample", timeout: 5, apiKey: "test")
        }
        try FileManager.default.removeItem(at: launcher)
        #expect(tools.claudeCommand.usesProfile)
        #expect(tools.claudeCommand.executable == nil)
    }

    @Test func brokenPreferenceCannotFallBackToAnotherAccount() throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let folders = space.folders()
        let tools = MacTools(folders: folders)
        let file = folders.support.appendingPathComponent("claude-profile")
        try FileManager.default.createDirectory(at: folders.support, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folders.location("~/.local/bin"), withIntermediateDirectories: true)
        let standard = folders.location("~/.local/bin/claude")
        try FileManager.default.createSymbolicLink(at: standard, withDestinationURL: URL(fileURLWithPath: "/usr/bin/false"))
        #expect(tools.claudeCommand.executable != nil)
        for text in ["", "missing", "../claude", "claude --version", "claude\nother", "/bin/sh"] {
            try text.write(to: file, atomically: true, encoding: .utf8)
            #expect(tools.claudeCommand.usesProfile)
            #expect(tools.claudeCommand.executable == nil)
        }
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: folders.location("~/missing"))
        #expect(tools.claudeCommand.usesProfile)
        #expect(tools.claudeCommand.executable == nil)
    }
}
