import AVFoundation
import Foundation

public enum EngineError: LocalizedError {
    case noAudio(String)
    case emptyFile(String)
    case ffmpegMissing
    case ffmpegFailed(String, Int32)

    public var errorDescription: String? {
        switch self {
        case .noAudio(let path): return "No readable audio track in \(path)"
        case .emptyFile(let name): return "\(name) is empty"
        case .ffmpegMissing: return "macOS cannot read this format and ffmpeg was not found (brew install ffmpeg)"
        case .ffmpegFailed(let name, let code): return "neither macOS nor ffmpeg can read \(name) (code \(code))"
        }
    }
}

/// Turns any recording into the 16 kHz mono WAV the speech models expect.
public enum AudioExtractor {
    static let sampleRate = 16_000.0

    /// Writes the (optionally trimmed) audio of `media` to `wav` and returns its duration in seconds.
    ///
    /// macOS formats (mov, mp4, m4a, wav) are read natively; others such as OBS's mkv go through ffmpeg.
    public static func extract(from media: URL, to wav: URL, start: Double?, stop: Double?) async throws -> Double {
        let size = (try? FileManager.default.attributesOfItem(atPath: media.path)[.size] as? Int) ?? nil
        if size == 0 { throw EngineError.emptyFile(media.lastPathComponent) }
        let asset = AVURLAsset(url: media)
        let tracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        if tracks.isEmpty {
            try runFFmpeg(media: media, wav: wav, start: start, stop: stop)
        } else {
            try await readNatively(asset: asset, tracks: tracks, wav: wav, start: start, stop: stop)
        }
        let file = try AVAudioFile(forReading: wav)
        return Double(file.length) / file.processingFormat.sampleRate
    }

    private static func readNatively(
        asset: AVURLAsset, tracks: [AVAssetTrack], wav: URL, start: Double?, stop: Double?
    ) async throws {
        let reader = try AVAssetReader(asset: asset)
        if start != nil || stop != nil {
            let duration = try await asset.load(.duration).seconds
            let from = CMTime(seconds: start ?? 0, preferredTimescale: 600)
            let to = CMTime(seconds: min(stop ?? duration, duration), preferredTimescale: 600)
            reader.timeRange = CMTimeRange(start: from, end: to)
        }

        // The mix output downmixes every audio track (e.g. mic + desktop) into one mono stream
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? EngineError.noAudio(asset.url.path) }

        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        let file = try AVAudioFile(forWriting: wav, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

        while let sampleBuffer = output.copyNextSampleBuffer() {
            let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { continue }
            buffer.frameLength = frames
            let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
                sampleBuffer, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
            if status == noErr { try file.write(from: buffer) }
        }
        if reader.status == .failed { throw reader.error ?? EngineError.noAudio(asset.url.path) }
    }

    private static func runFFmpeg(media: URL, wav: URL, start: Double?, stop: Double?) throws {
        let candidates = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
        guard let ffmpeg = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw EngineError.ffmpegMissing
        }
        var arguments = ["-v", "error", "-y"]
        if let start { arguments += ["-ss", String(start)] }
        if let stop { arguments += ["-to", String(stop)] }
        arguments += ["-i", media.path, "-vn", "-ac", "1", "-ar", String(Int(sampleRate)), "-c:a", "pcm_f32le", wav.path]

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpeg)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw EngineError.ffmpegFailed(media.lastPathComponent, process.terminationStatus)
        }
    }
}
