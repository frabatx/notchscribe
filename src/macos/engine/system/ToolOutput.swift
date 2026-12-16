import Foundation

/// Runs a configured tool. Drain both pipes while the child is alive: a full stderr pipe
/// can otherwise block the child before it closes stdout. Keep errors out of successful JSON.
package enum ToolOutput {
    package static func run(
        _ process: Process, timeout: TimeInterval? = nil, onLine: (String) -> Void
    ) async throws -> (status: Int32, lines: [String]) {
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        try Task.checkCancellation()
        try process.run()
        let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        if let timeout { DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer) }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler {
            async let errorText = drain(errors.fileHandleForReading)
            var lines: [String] = []
            do {
                for try await line in output.fileHandleForReading.bytes.lines {
                    lines.append(line)
                    onLine(line)
                }
            } catch {
                if process.isRunning { process.terminate() }
                throw error
            }
            let diagnostics = await errorText
            process.waitUntilExit()
            try Task.checkCancellation()
            if process.terminationStatus != 0, let last = diagnostics.split(separator: "\n").last {
                lines.append(String(last))
            }
            return (process.terminationStatus, lines)
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    private static func drain(_ handle: FileHandle) async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                // Only the last diagnostic is reported. Discard old bytes even
                // when a tool streams an entire progress log on stderr.
                let limit = 64 * 1024
                var tail = Data()
                while let chunk = try? handle.read(upToCount: limit), !chunk.isEmpty {
                    tail.append(chunk)
                    if tail.count > limit { tail.removeFirst(tail.count - limit) }
                }
                continuation.resume(returning: String(decoding: tail, as: UTF8.self))
            }
        }
    }
}
