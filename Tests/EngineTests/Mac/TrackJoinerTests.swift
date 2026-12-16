import AVFoundation
import EngineCore
import EngineMac
import Foundation
import Testing

@Suite struct TrackJoinerTests {
    /// A second of tone in an AAC .m4a, as the app's tracks.
    private func writeTone(_ url: URL, seconds: Double = 1) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
        ])
        let frames = AVAudioFrameCount(48_000 * seconds)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for index in 0..<Int(frames) { buffer.floatChannelData![0][index] = sin(Float(index) * 0.05) * 0.3 }
        try file.write(from: buffer)
    }

    @Test func thePiecesBecomeOneCallWithSilenceInBetween() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("parts-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let package = MeetingPackage(folder: root)
        try writeTone(package.micURL(part: 1))
        try writeTone(package.micURL(part: 2))
        try writeTone(package.callURL(part: 1))
        try writeTone(package.callURL(part: 2))
        #expect(package.micURL(part: 2).lastPathComponent == "mic-2.m4a" && package.micURL(part: 1) == package.micURL)
        // The second piece starts at 3 s: 2 s of silence after the first second
        try MeetingPackage.append(RecordingPart(part: 2, start: 3, stoppedAt: 1, reason: "prova"), to: package.partsURL)
        #expect(try await joinRecordingParts(package) == 2)
        for track in [package.micURL, package.callURL] {
            let seconds = CMTimeGetSeconds(try await AVURLAsset(url: track).load(.duration))
            #expect(abs(seconds - 4) < 0.2, "\(track.lastPathComponent): \(seconds) s")
        }
        let kept = try FileManager.default.contentsOfDirectory(atPath: package.piecesFolder.path).sorted()
        #expect(kept == ["call-1.m4a", "call-2.m4a", "mic-1.m4a", "mic-2.m4a"])
        #expect(!FileManager.default.fileExists(atPath: package.micURL(part: 2).path))
    }
}
