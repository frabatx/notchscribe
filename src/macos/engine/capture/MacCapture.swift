import AVFoundation
import CoreGraphics
import EngineCore
import Foundation
import ScreenCaptureKit

/// Optional external samples replace both system inputs. The recording test uses
/// this to exercise both AAC writers without reading the user's mic or desktop audio.
package protocol MacAudioInput: AnyObject {
    func start(on queue: DispatchQueue, deliver: @escaping (CMSampleBuffer, SCStreamOutputType) -> Void)
    func stop()
}

@MainActor
package final class MacCapture: CaptureService {
    private var filter: SCContentFilter?
    private let audioInput: MacAudioInput?

    package init(filter: SCContentFilter? = nil, audioInput: MacAudioInput? = nil) {
        self.filter = filter
        self.audioInput = audioInput
    }

    package static func applicationFilter(bundle: String, in content: SCShareableContent) throws -> SCContentFilter {
        try Recorder.target(for: CaptureInput(source: .app, appID: bundle), in: content).filter
    }

    /// Keep a system picker grant intact instead of re-resolving the selection by title.
    package func switchSource(_ recorder: any MeetingRecorder<CGImage>, input: CaptureInput,
                                     filter: SCContentFilter) async throws {
        guard let recorder = recorder as? Recorder else { throw CancellationError() }
        _ = try await recorder.switchTo(input, using: filter)
        // Only a successful live change replaces the grant for subsequent pieces.
        self.filter = filter
    }

    package func makeRecorder(
        package: MeetingPackage, input: CaptureInput, part: Int, startOffset: Double, microphoneOff: Bool
    ) -> any MeetingRecorder<CGImage> {
        Recorder(package: package, preset: input, part: part, startOffset: startOffset, microphoneOff: microphoneOff,
                 selectedFilter: filter, audioInput: audioInput)
    }

    package func joinParts(_ package: MeetingPackage) async throws -> Int {
        try await joinRecordingParts(package)
    }

    package func permissionDenied(_ error: Error) -> Bool {
        error.localizedDescription.contains("TCC") || (error as? SCStreamError)?.code == .userDeclined
    }

    package func stoppedByUser(_ error: Error) -> Bool {
        (error as? SCStreamError)?.code == .userStopped
    }

    package func preview(_ input: CaptureInput) async -> (image: CGImage?, problem: String?) {
        guard input.source != .audio else { return (nil, nil) }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            let target = try await Recorder.resolvedTarget(for: input, in: content)
            if let call = target.callWindow, !call.window.isOnScreen {
                return (nil, "The Teams call window isn't on screen (minimized or on another desktop): "
                    + "the picture stays empty until you bring it back. The audio is recorded anyway.")
            }
            if let app = target.hiddenApp {
                // ScreenCaptureKit only says "audio/video capture failure": say what it means
                return (nil, "\(app) is open but has no windows on screen: the picture stays empty "
                    + "until you open one (the call). Its audio is recorded anyway.")
            }
            let config = SCStreamConfiguration()
            config.width = 960
            config.height = max(1, Int(960 * target.size.height / max(target.size.width, 1)))
            config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: target.filter, configuration: config)
            return (image, nil)
        } catch let error as RecorderError {
            return (nil, error.localizedDescription)
        } catch {
            return (nil, "Preview failed: \(error.localizedDescription)")
        }
    }
}
