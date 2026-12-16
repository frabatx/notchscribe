import AVFoundation
import EngineCore
import Foundation

/// Walks through the video at a fixed interval: keeps a screenshot (with its text) whenever the screen
/// changed, and notes who Teams or Google Meet shows as speaking.
///
/// Times in the result are relative to `start`, like the transcript's; file names use the video's own time.
public enum VideoScanner {
    public static func scan(
        media: URL, from start: Double, duration: Double, interval: Double, outputDir: URL,
        changeThreshold: Double = 0.95
    ) async throws -> VideoScanResult {
        let asset = AVURLAsset(url: media)
        // Formats macOS cannot open (e.g. mkv) have no readable video track: audio-only result
        guard let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty else {
            return VideoScanResult(frames: [], speaking: [])
        }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let tolerance = CMTime(seconds: min(1, interval / 2), preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        let framesDir = outputDir.appendingPathComponent("frames")
        try FileManager.default.createDirectory(at: framesDir, withIntermediateDirectories: true)

        let times = stride(from: start, to: start + duration, by: interval).map {
            CMTime(seconds: $0, preferredTimescale: 600)
        }
        var frames: [Frame] = []
        var speaking: [SpeakingSample] = []
        var people: [String: Int] = [:]  // frames in which each name appears
        var lastKept: [UInt8]?
        var speakers = SpeakerReader()

        // Small batches: the generator decodes ahead, and a whole call at once would hold many frames in memory
        let batches = stride(from: 0, to: times.count, by: 20).map { Array(times[$0..<min($0 + 20, times.count)]) }
        for batch in batches {
          for await result in generator.images(for: batch) {
            guard case .success(requestedTime: let requested, image: let image, actualTime: _) = result else { continue }
            // Release each frame's bitmaps and Vision buffers right away instead of at the end of the loop
            try autoreleasepool {
                guard let bitmap = RGBAImage(image) else { return }
                let time = requested.seconds - start

                // Every look is recorded: "nobody named lit" is evidence too (it points at the recorder)
                let name = speakers.speaker(in: bitmap, image: image)
                speaking.append(SpeakingSample(time: time, name: name))

                let thumbnail = bitmap.grayThumbnail()
                if let lastKept, similarity(lastKept, thumbnail) >= changeThreshold { return }
                lastKept = thumbnail
                let file = "frames/frame_\(String(format: "%06d", Int(requested.seconds))).jpg"
                try writeJPEG(image, to: outputDir.appendingPathComponent(file))
                let text = TextReader.screenText(image)
                text.people.forEach { people[$0, default: 0] += 1 }
                frames.append(Frame(time: time, file: file, lines: text.lines, headlines: text.headlines))
            }
          }
        }
        let minimum = max(2, frames.count / 4)
        let participants = people.filter { $0.value >= minimum }.keys.sorted()
        return VideoScanResult(
            frames: frames, speaking: speaking, participants: participants, namesSeen: people.keys.sorted())
    }
}
