import Foundation

/// Only what the capture needs. The rest of the preset (notes, voices, etc.) stays with the app.
package struct CaptureInput: Sendable, Equatable {
    package enum Source: String, Codable, CaseIterable, Sendable {
        case teams, app, window, display, audio
    }

    package let source: Source
    package let appID: String?
    package let windowTitle: String?
    package let displayID: UInt32?
    package let microphoneID: String?

    package init(source: Source, appID: String? = nil, windowTitle: String? = nil,
                 displayID: UInt32? = nil, microphoneID: String? = nil) {
        self.source = source
        self.appID = appID
        self.windowTitle = windowTitle
        self.displayID = displayID
        self.microphoneID = microphoneID
    }
}

package struct WindowsSeen: Sendable {
    package let titles: [String]
    package let callWindow: String?

    package init(titles: [String], callWindow: String?) {
        self.titles = titles
        self.callWindow = callWindow
    }
}

/// One synchronized capture of microphone, call audio and (optionally) screen.
/// A preview stays in the native format shared by the adapter and the UI.
package protocol MeetingRecorder<Preview>: AnyObject {
    associatedtype Preview
    var package: MeetingPackage { get }
    var microphoneInUse: String? { get }
    var callBuffersReceived: Int { get }
    var elapsed: Double { get }
    var onStop: ((Error) -> Void)? { get set }
    var onWarning: ((String) -> Void)? { get set }
    var onWindows: ((WindowsSeen) -> Void)? { get set }
    var onSpeaker: ((String) -> Void)? { get set }
    var onSample: ((SpeakingSample) -> Void)? { get set }
    var onPreview: ((Preview) -> Void)? { get set }
    var onLevels: ((Float, Float) -> Void)? { get set }

    @MainActor func startCaptions(localeID: String, receive: @escaping @MainActor (String, String, Bool) -> Void) async
    @MainActor func start() async throws -> WindowsSeen
    @MainActor func switchTo(_ input: CaptureInput) async throws -> WindowsSeen
    /// Idempotent. Also closes captions on a failed or cancelled start.
    @MainActor func stop() async
    func setMicrophone(off: Bool, record: Bool)
    func mark(note: String?)
}

extension MeetingRecorder {
    /// Initial and resumed captures both acquire recognizers before opening the streams.
    /// A stop during that await cancels the start and releases the recognizers.
    @MainActor package func start(
        localeID: String, onCaption: @escaping @MainActor (String, String, Bool) -> Void
    ) async throws -> WindowsSeen {
        do {
            try Task.checkCancellation()
            await startCaptions(localeID: localeID, receive: onCaption)
            try Task.checkCancellation()
            return try await start()
        } catch {
            await stop()
            throw error
        }
    }
}

@MainActor
package protocol CaptureService<Preview> {
    associatedtype Preview
    func makeRecorder(package: MeetingPackage, input: CaptureInput, part: Int, startOffset: Double,
                      microphoneOff: Bool) -> any MeetingRecorder<Preview>
    func preview(_ input: CaptureInput) async -> (image: Preview?, problem: String?)
    func joinParts(_ package: MeetingPackage) async throws -> Int
    func permissionDenied(_ error: Error) -> Bool
    func stoppedByUser(_ error: Error) -> Bool
}
