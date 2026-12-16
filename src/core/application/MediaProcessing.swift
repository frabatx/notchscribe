import EngineCore
import Foundation

/// Native decoding and OCR supply portable values to the transcript pipeline.
package protocol MediaProcessing: Sendable {
    func extract(from media: URL, to wav: URL, start: Double?, stop: Double?) async throws -> Double
    func scan(media: URL, from start: Double, duration: Double, interval: Double, outputDir: URL) async throws -> VideoScanResult
    func readFrames(_ package: MeetingPackage) -> VideoScanResult
}

/// A change is one locked read-modify-write transaction. Model inference must finish
/// before acquiring the lock. The app and engine may both be updating the same library.
package protocol VoiceStorage: Sendable {
    var libraryURL: URL { get }
    var unknownURL: URL { get }
    func updateLibrary<T>(_ change: (inout VoiceLibrary) throws -> T) throws -> T
    func updateUnknown<T>(_ change: (inout UnknownVoices) throws -> T) throws -> T
}

extension VoiceStorage {
    func library() -> VoiceLibrary { VoiceLibrary.load(from: libraryURL) }
    func unknown() -> UnknownVoices { UnknownVoices.load(from: unknownURL) }
}

package struct CommandFailure: LocalizedError {
    package let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
