import ApplicationCore
import EngineCore
import Foundation
import Testing

/// A simulated recorder with a string preview. No device, model or permission is needed.
private final class SimulatedRecorder: MeetingRecorder {
    enum Failure: Error { case denied }
    let package: MeetingPackage
    init(_ package: MeetingPackage = MeetingPackage(folder: FileManager.default.temporaryDirectory)) { self.package = package }
    let microphoneInUse: String? = nil
    let callBuffersReceived = 0
    let elapsed = 0.0
    var onPreview: ((String) -> Void)?
    var onStop: ((Error) -> Void)?
    var onWarning: ((String) -> Void)?
    var onWindows: ((WindowsSeen) -> Void)?
    var onSpeaker: ((String) -> Void)?
    var onSample: ((SpeakingSample) -> Void)?
    var onLevels: ((Float, Float) -> Void)?
    var events: [String] = []
    var deny = false
    var cancelDuringCaptions = false

    @MainActor func startCaptions(
        localeID: String, receive: @escaping @MainActor (String, String, Bool) -> Void
    ) async {
        events.append(localeID)
        if cancelDuringCaptions { withUnsafeCurrentTask { $0?.cancel() } }
        receive("sample", "Call", true)
    }

    @MainActor func start() async throws -> WindowsSeen {
        events.append("start")
        if deny { throw Failure.denied }
        onPreview?("frame")
        return WindowsSeen(titles: ["Demo"], callWindow: nil)
    }

    @MainActor func stop() async { events.append("stop") }
    @MainActor func switchTo(_ input: CaptureInput) async throws -> WindowsSeen {
        WindowsSeen(titles: [], callWindow: nil)
    }
    func setMicrophone(off: Bool, record: Bool) {}
    func mark(note: String?) {}
}

@MainActor
@Suite struct CaptureTests {
    @Test func opensCaptionsBeforeCaptureAndRoutesCallbacks() async throws {
        let fake = SimulatedRecorder()
        let recorder: any MeetingRecorder<String> = fake
        var output: [String] = []
        recorder.onPreview = { output.append($0) }
        let seen = try await recorder.start(localeID: "it") { text, speaker, final in
            if final { output.append("\(speaker) \(text)") }
        }
        #expect(seen.titles == ["Demo"])
        #expect(output == ["Call sample", "frame"])
        #expect(fake.events == ["it", "start"])
        await recorder.stop()
        #expect(fake.events == ["it", "start", "stop"])
    }

    @Test func deniedCaptureClosesCaptionsAndPropagatesTheError() async {
        let recorder = SimulatedRecorder()
        recorder.deny = true
        do {
            _ = try await recorder.start(localeID: "it") { _, _, _ in }
            Issue.record("capture unexpectedly succeeded")
        } catch SimulatedRecorder.Failure.denied {
            #expect(recorder.events == ["it", "start", "stop"])
        } catch { Issue.record("unexpected error: \(error)") }
    }

    @Test func stopDuringCaptionSetupDoesNotReopenTheMicrophone() async {
        let recorder = SimulatedRecorder()
        recorder.cancelDuringCaptions = true
        let attempt = Task { try await recorder.start(localeID: "it") { _, _, _ in } }
        do {
            _ = try await attempt.value
            Issue.record("cancelled capture started")
        } catch is CancellationError {
            #expect(recorder.events == ["it", "stop"])
        } catch { Issue.record("unexpected error: \(error)") }
    }
}

@MainActor
private final class SimulatedCapture: CaptureService {
    var recorders: [SimulatedRecorder] = []
    var deny = false
    func makeRecorder(package: MeetingPackage, input: CaptureInput, part: Int, startOffset: Double,
                      microphoneOff: Bool) -> any MeetingRecorder<String> {
        let recorder = SimulatedRecorder(package)
        recorder.deny = deny
        recorders.append(recorder)
        return recorder
    }
    func preview(_ input: CaptureInput) async -> (image: String?, problem: String?) { (nil, nil) }
    func joinParts(_ package: MeetingPackage) async throws -> Int { package.parts().count + 1 }
    func permissionDenied(_ error: Error) -> Bool { error is SimulatedRecorder.Failure }
    func stoppedByUser(_ error: Error) -> Bool { false }
}

@MainActor
@Suite struct SessionTests {
    private func open(_ recorder: any MeetingRecorder<String>) async throws -> WindowsSeen {
        try await recorder.start(localeID: "en_US") { _, _, _ in }
    }

    @Test func startTwiceInTheSameSecondAndRecover() async throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let folders = space.folders()
        let marker = folders.support.appendingPathComponent("current.json")
        let service = SimulatedCapture()
        let session = RecordingSession(service: service, trackingURL: marker) { _ in Issue.record("Unexpected trash") }
        let preset = Settings.defaults(in: folders).presets[2]
        let date = Date()
        let first = try await session.start(in: folders.recordings, at: date, preset: preset, recorderName: "Host", open: open)
        #expect(CurrentRecording.load(from: marker)?.folder == first.package.folder.path)
        #expect(try first.package.readInfo().presetID == preset.id.uuidString)
        let retry = session.recover(byUser: false, reason: "interrupted", delay: .zero,
                                    input: { (preset.captureInput, false) }, open: open) { result in
            #expect((try? result.get().part) == 2)
        }
        #expect(retry)
        for _ in 0..<200 where session.resuming { try await Task.sleep(for: .milliseconds(5)) }
        #expect(session.part == 2)
        #expect(first.package.parts().first?.reason == "interrupted")
        await session.close()
        #expect(CurrentRecording.load(from: marker) == nil)
        let second = try await session.start(in: folders.recordings, at: date, preset: preset, recorderName: "Host", open: open)
        #expect(second.package.folder.lastPathComponent == first.package.folder.lastPathComponent + " 2")
        await session.close()
        service.deny = true
        await #expect(throws: SimulatedRecorder.Failure.self) {
            _ = try await session.start(in: folders.recordings, at: date, preset: preset, recorderName: "Host", open: open)
        }
        #expect(session.recorder == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folders.recordings.path).count == 2)
        #expect(CurrentRecording.load(from: marker) == nil)
    }

    @Test func cannotResumeWithoutSavingTheNewAudioOffset() async throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let folders = space.folders()
        let service = SimulatedCapture()
        let session = RecordingSession(service: service, trackingURL: folders.support.appendingPathComponent("current.json")) { _ in
            Issue.record("Recovery must not discard the previous audio")
        }
        let preset = Settings.defaults(in: folders).presets[2]
        let first = try await session.start(in: folders.recordings, at: Date(), preset: preset, recorderName: "Host", open: open)
        try FileManager.default.createDirectory(at: first.package.partsURL, withIntermediateDirectories: false)
        var failed = false
        let retry = session.recover(byUser: false, reason: "interrupted", delay: .zero,
                                    input: { (preset.captureInput, false) }, open: open) { result in
            if case .failure = result { failed = true }
        }
        #expect(retry)
        for _ in 0..<200 where session.resuming { try await Task.sleep(for: .milliseconds(5)) }
        #expect(failed)
        #expect(session.part == 1)
        #expect(session.recorder === first)
        #expect(service.recorders.last?.events.last == "stop")
        await session.close()
    }

    @Test func stopWaitsForAnOpeningSegmentBeforeReleasingItsFolder() async throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let folders = space.folders()
        let service = SimulatedCapture()
        let marker = folders.support.appendingPathComponent("current.json")
        let session = RecordingSession(service: service, trackingURL: marker) { _ in Issue.record("Unexpected trash") }
        let preset = Settings.defaults(in: folders).presets[2]
        let first = try await session.start(in: folders.recordings, at: Date(), preset: preset, recorderName: "Host", open: open)
        let retry = session.recover(
            byUser: false, reason: "interrupt", delay: .zero, input: { (preset.captureInput, true) },
            open: { recorder in
                let seen = try await self.open(recorder)
                // A native start may finish successfully even after the host has cancelled it.
                try? await Task.sleep(for: .seconds(5))
                return seen
            }, completed: { _ in Issue.record("Late completion after Stop") })
        #expect(retry)
        for _ in 0..<200 where service.recorders.count == 1 { try await Task.sleep(for: .milliseconds(5)) }
        try #require(service.recorders.count == 2)
        await session.close()
        #expect(service.recorders.last?.events.last == "stop")
        #expect(first.package.parts().count == 1)
        #expect(session.recorder == nil)
        #expect(!session.resuming)
        #expect(CurrentRecording.load(from: marker) == nil)
    }
}
