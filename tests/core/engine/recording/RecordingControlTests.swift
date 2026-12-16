import EngineCore
import Foundation
import Testing

@Suite struct RecordingControlTests {
    private func info(_ source: String) -> MeetingInfo {
        MeetingInfo(title: "Example", started: Date(), recorder: "Example", source: source,
                    preset: "Demo", headphones: true, obsidianFolder: nil)
    }

    @Test func missingAndUnreadableTeamsTracksBothWarn() {
        let meeting = info("teams")
        for present in [true, false] {
            #expect(meeting.audioWarnings(callRead: false, micRead: true, callFileExists: present).count == 1)
        }
        #expect(meeting.audioWarnings(callRead: true, micRead: true, callFileExists: true).isEmpty)
        #expect(meeting.audioWarnings(callRead: true, micRead: false, callFileExists: true).count == 1)
    }

    @Test func aRoomMayHaveOnlyAMicrophone() {
        var meeting = info("audio")
        #expect(meeting.audioWarnings(callRead: false, micRead: true, callFileExists: false).isEmpty)
        meeting.callWindow = "Demo"
        #expect(!meeting.audioWarnings(callRead: false, micRead: true, callFileExists: false).isEmpty)
    }

    @Test @MainActor func periodicCheckWaitsForSourceChange() async throws {
        let queue = CaptureQueue()
        var events: [String] = []
        let first = Task {
            try await queue.perform {
                events.append("starting")
                await Task.yield()
                events.append("started")
            }
        }
        while events.isEmpty { await Task.yield() }
        try await queue.perform { events.append("follow") }
        try await first.value
        #expect(events == ["starting", "started", "follow"])
    }

    @Test @MainActor func stopWaitsForPendingAudioAndRejectsLateChanges() async throws {
        let queue = CaptureQueue()
        var started = false
        var finished = false
        let first = Task {
            try await queue.perform {
                started = true
                await Task.yield()
                finished = true
            }
        }
        while !started { await Task.yield() }
        await queue.close()
        #expect(finished)
        try await first.value
        do {
            _ = try await queue.perform { Issue.record("capture restarted after stop") }
            Issue.record("expected cancellation")
        } catch is CancellationError {}
    }
}
