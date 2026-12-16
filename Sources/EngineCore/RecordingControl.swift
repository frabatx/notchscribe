import Foundation

/// A change of source, the periodic check of Teams and the closing of the capture all
/// affect the same streams. Main actor isolation alone doesn't serialize their awaits.
@MainActor
package final class CaptureQueue {
    private var tail: Task<Void, Never>?
    private var closed = false

    package init() {}

    package func perform<T>(_ action: @escaping @MainActor () async throws -> T) async throws -> T {
        guard !closed else { throw CancellationError() }
        let previous = tail
        let job = Task {
            await previous?.value
            guard !closed else { throw CancellationError() }
            return try await action()
        }
        tail = Task { _ = await job.result }
        return try await job.value
    }

    /// Wait for a change already in flight and skip any that have not started yet.
    package func close() async {
        closed = true
        await tail?.value
        tail = nil
    }
}

extension MeetingInfo {
    /// A meeting in person may have just a microphone. A missing Teams track, however,
    /// is worth calling out even if no file was created at all.
    package func audioWarnings(callRead: Bool, micRead: Bool, callFileExists: Bool) -> [String] {
        if !callRead && micRead && (source == "teams" || callWindow != nil || callFileExists) {
            return ["No separate audio from the call was recorded. Only the microphone is available. Remote voices may be missing."]
        }
        if callRead && !micRead {
            return ["No microphone audio was recorded. Only the call track is available. Do not guess what the recorder said."]
        }
        return []
    }
}
