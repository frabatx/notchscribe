import ApplicationCore
import EngineCore
import Foundation

package struct MacMedia: MediaProcessing {
    package init() {}

    package func extract(from media: URL, to wav: URL, start: Double?, stop: Double?) async throws -> Double {
        try await AudioExtractor.extract(from: media, to: wav, start: start, stop: stop)
    }

    package func scan(
        media: URL, from start: Double, duration: Double, interval: Double, outputDir: URL
    ) async throws -> VideoScanResult {
        try await VideoScanner.scan(media: media, from: start, duration: duration, interval: interval, outputDir: outputDir)
    }

    package func readFrames(_ package: MeetingPackage) -> VideoScanResult {
        let read = FrameReader.read(package)
        return VideoScanResult(frames: read.frames, speaking: [], participants: read.participants, namesSeen: read.namesSeen)
    }
}
