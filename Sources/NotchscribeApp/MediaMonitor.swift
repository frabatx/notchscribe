import ApplicationCore
import Combine
import CoreGraphics
import EngineCore
import Foundation

/// What the panel's "Media" box shows: a picture of what is (or would be) recorded, and how loud the microphone
/// and the call are. Kept apart from AppModel: it changes ten times a second, and each change of AppModel makes
/// the panel measure itself again.
@MainActor
final class MediaMonitor: ObservableObject {
    @Published private(set) var preview: CGImage?
    /// Why there is no picture: Teams closed, the window gone…
    @Published private(set) var problem: String?
    @Published private(set) var microphoneLevel: Float = 0
    @Published private(set) var callLevel: Float = 0
    /// "Test": the chosen microphone is listened to for a few seconds, before recording
    @Published private(set) var testingMicrophone = false

    private let capture: any CaptureService<CGImage>
    private let devices: any CaptureDevices

    init(capture: any CaptureService<CGImage>, devices: any CaptureDevices) {
        self.devices = devices
        self.capture = capture
    }

    private var previews: Task<Void, Never>?
    private var tester: (any MicrophoneTest)?
    private var testEnd: Task<Void, Never>?

    // MARK: - Picture

    /// Before recording: every 3 seconds, a screenshot made exactly as the recording would make it.
    func startPreviews(_ current: @escaping @MainActor () -> Preset) {
        guard previews == nil else { return }
        previews = Task { [weak self] in
            while !Task.isCancelled {
                await self?.takePreview(of: current(), current: current)
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    func stopPreviews() {
        previews?.cancel()
        previews = nil
    }

    /// Right after a new choice, without waiting for the next round.
    func refreshPreview(_ current: @escaping @MainActor () -> Preset) {
        Task { await takePreview(of: current(), current: current) }
    }

    private func takePreview(of preset: Preset, current: @MainActor () -> Preset) async {
        let result = await capture.preview(preset.captureInput)
        // A slow screenshot of the previous choice must not replace the new one.
        guard current() == preset else { return }
        show(result.image, problem: result.problem)
    }

    /// While recording: the recorder's last picture.
    func show(_ image: CGImage?, problem: String? = nil) {
        preview = image
        self.problem = problem
    }

    // MARK: - Sound

    func setLevels(microphone: Float, call: Float) {
        microphoneLevel = microphone
        callLevel = call
    }

    func clear() {
        stopPreviews()
        stopMicrophoneTest()
        show(nil)
        setLevels(microphone: 0, call: 0)
    }

    /// Listens to the microphone for 20 seconds (or until "Stop") to see it moves when you speak. Nothing is saved.
    /// Not automatic: opening a Bluetooth headset's microphone puts it in call mode, and music gets worse.
    func testMicrophone(_ id: String?) {
        stopMicrophoneTest()
        guard let tester = devices.testMicrophone(id) else {
            problem = "Can't open this microphone"
            return
        }
        tester.onLevel = { [weak self] level in
            Task { @MainActor in
                guard let self, self.testingMicrophone else { return }
                self.microphoneLevel = level
            }
        }
        tester.start()
        self.tester = tester
        testingMicrophone = true
        testEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled else { return }
            self?.stopMicrophoneTest()
        }
    }

    func stopMicrophoneTest() {
        testEnd?.cancel()
        testEnd = nil
        tester?.stop()
        tester = nil
        if testingMicrophone {
            testingMicrophone = false
            microphoneLevel = 0
        }
    }
}
