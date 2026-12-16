import AVFoundation
import CoreGraphics
import EngineCore

@MainActor
package struct MacDevices: CaptureDevices {
    package init() {}

    package var mainDisplay: UInt32 { CGMainDisplayID() }
    package func sources() async -> [SourceOption] { await SourceCatalog.load() }
    package func microphones() -> [Microphone] { availableMicrophones() }
    package func microphoneID(_ chosen: String?) -> String? { effectiveMicrophoneID(chosen) }
    package func name(of microphoneID: String?) -> String? { microphoneName(microphoneID) }
    package func testMicrophone(_ id: String?) -> (any MicrophoneTest)? { MicrophoneTester(microphoneID: id) }
    package func appsUsingMicrophone() -> Set<String> { MicrophoneWatcher.appsUsingMicrophone() }
    package func callWindowTitles() -> [String] { teamsWindowTitles() }

    package func observeMicrophones(_ changed: @escaping @MainActor () -> Void) -> AnyObject {
        MicrophoneObservation(changed)
    }
}

/// The app owns the observation for the lifetime of its model.
private final class MicrophoneObservation {
    private let observers: [NSObjectProtocol]

    init(_ changed: @escaping @MainActor () -> Void) {
        observers = [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in changed() }
            }
        }
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }
}
