import ApplicationCore
import EngineCore
import EngineMac
import Foundation
import Testing

@Suite struct ToolOutputTests {
    @Test func childOnlyReceivesAnExplicitCredential() async throws {
        let runner = MacTools()
        for key in ["sample", nil] {
            let check = key == nil
                ? #"test -z "$ANTHROPIC_API_KEY""#
                : #"test "$ANTHROPIC_API_KEY" = sample && test -z "$ANTHROPIC_BASE_URL""#
            let result = try await runner.execute(
                URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", #"test -z "$ANTHROPIC_AUTH_TOKEN" && "# + check],
                in: FileManager.default.temporaryDirectory, apiKey: key, timeout: 5, priority: .utility, onLine: { _ in })
            #expect(result.status == 0)
            #expect(result.lines.isEmpty)
        }
    }

    @Test func verboseToolCannotBlockTheOutputPipe() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "head -c 1048576 /dev/zero >&2; echo >&2; echo problem >&2; echo done; exit 7"]
        let result = try await ToolOutput.run(process, timeout: 10) { _ in }
        #expect(result.status == 7)
        #expect(result.lines == ["done", "problem"])
    }

    @Test func timedOutToolReleasesBothPipes() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["4"]
        let result = try await ToolOutput.run(process, timeout: 0.1) { _ in }
        #expect(result.status == 15)
        #expect(!process.isRunning)
    }

    @Test func successfulOutputContainsOnlyStdout() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "echo progress >&2; echo result"]
        let result = try await ToolOutput.run(process, timeout: 10) { _ in }
        #expect(result.status == 0)
        #expect(result.lines == ["result"])
    }
}
