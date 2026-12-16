import AVFoundation
import EngineCore
import EngineMac
import Foundation
import Testing

@Suite struct AudioTests {
    /// Sends `seconds` of a 440 Hz tone in the given format, in 20 ms pieces as a capture would, from `start`.
    private func feed(_ writer: TrackWriter, rate: Double, channels: AVAudioChannelCount, interleaved: Bool = false,
                      seconds: Double, from start: Double) {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: channels, interleaved: interleaved)!
        let piece = AVAudioFrameCount(rate / 50)
        var frame = 0
        while Double(frame) < seconds * rate {
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: piece)!
            buffer.frameLength = piece
            let list = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
            for audio in list {
                let samples = audio.mData!.assumingMemoryBound(to: Float.self)
                let perBuffer = Int(audio.mDataByteSize) / MemoryLayout<Float>.size
                let step = interleaved ? Int(channels) : 1
                for index in 0..<perBuffer {
                    let time = Double(frame + index / step) / rate
                    samples[index] = Float(0.5 * sin(2 * .pi * 440 * time))
                }
            }
            let time = CMTime(seconds: start + Double(frame) / rate, preferredTimescale: 1_000_000)
            writer.append(buffer.sampleBuffer(at: time)!)
            frame += Int(piece)
        }
    }

    /// Duration and loudness of a written track, read back the way the engine reads it.
    private func readBack(_ url: URL) async throws -> (duration: Double, rms: Float) {
        let wav = url.deletingPathExtension().appendingPathExtension("wav")
        let duration = try await AudioExtractor.extract(from: url, to: wav, start: nil, stop: nil)
        let file = try AVAudioFile(forReading: wav)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        let samples = UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))
        let rms = (samples.reduce(0) { $0 + $1 * $1 } / Float(max(samples.count, 1))).squareRoot()
        return (duration, rms)
    }

    private func temporaryTrack() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("notchscribe-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("mic.m4a")
    }

    @Test func bluetoothHeadsetMicrophoneIsSaved() async throws {
        // A headset in call mode sends 24 kHz mono: the file used to stay empty
        let url = try temporaryTrack()
        let writer = try TrackWriter(url: url, channels: 1, start: .zero)
        feed(writer, rate: 24_000, channels: 1, seconds: 2, from: 0)
        #expect(writer.failure == nil)
        await writer.finish()
        let track = try await readBack(url)
        #expect(abs(track.duration - 2) < 0.15)
        #expect(track.rms > 0.2)
    }

    @Test func microphoneTurnedOffKeepsTheTimeButNotTheVoice() async throws {
        // 1 s of voice, 2 s with the microphone off, 1 s of voice: the track stays 4 s long, the middle silent
        let url = try temporaryTrack()
        let writer = try TrackWriter(url: url, channels: 1, start: .zero)
        feed(writer, rate: 48_000, channels: 1, seconds: 1, from: 0)
        writer.silenced = true
        feed(writer, rate: 48_000, channels: 1, seconds: 2, from: 1)
        writer.silenced = false
        feed(writer, rate: 48_000, channels: 1, seconds: 1, from: 3)
        await writer.finish()
        let track = try await readBack(url)
        #expect(abs(track.duration - 4) < 0.15)
        // Half the time at 0.35 rms, half silent: about 0.25 overall
        #expect(track.rms > 0.18 && track.rms < 0.3)

        let silent = try temporaryTrack()
        let off = try TrackWriter(url: silent, channels: 1, start: .zero)
        off.silenced = true
        feed(off, rate: 48_000, channels: 1, seconds: 1, from: 0)
        await off.finish()
        #expect(try await readBack(silent).rms < 0.001)
    }

    @Test func mutedStretchesFromTheSwitches() {
        let switches = [MuteEntry(time: 10, off: true), MuteEntry(time: 25, off: false), MuteEntry(time: 40, off: true)]
        let stretches = mutedStretches(switches, until: 60)
        #expect(stretches.map(\.start) == [10, 40] && stretches.map(\.end) == [25, 60])
        #expect(mutedStretches([], until: 60).isEmpty)
    }

    @Test func switchingMicrophoneMidCallKeepsTheSpeed() async throws {
        // Built-in mic, then a headset, then a stereo USB mic: each part must keep its real length
        let url = try temporaryTrack()
        let writer = try TrackWriter(url: url, channels: 1, start: .zero)
        feed(writer, rate: 48_000, channels: 1, seconds: 1, from: 0)
        feed(writer, rate: 24_000, channels: 1, seconds: 1, from: 1)
        feed(writer, rate: 16_000, channels: 2, interleaved: true, seconds: 1, from: 2)
        #expect(writer.failure == nil)
        await writer.finish()
        let track = try await readBack(url)
        #expect(abs(track.duration - 3) < 0.15)
        #expect(track.rms > 0.2)
    }

    @Test func emptyTrackGivesAClearError() async throws {
        let url = try temporaryTrack()
        FileManager.default.createFile(atPath: url.path, contents: Data())
        await #expect(throws: EngineError.self) {
            try await AudioExtractor.extract(from: url, to: url.appendingPathExtension("wav"), start: nil, stop: nil)
        }
    }

    @Test func warningsOpenTheTranscript() {
        let result = EngineResult(
            title: "Prova", date: nil, duration: 60, offset: 0, words: [], turns: [], utterances: [], voiceNames: [:],
            speaking: [], participants: [], recorder: "Ferruccio", frames: [],
            warnings: ["Il microfono non è stato registrato"], timings: [:])
        let markdown = MarkdownWriter.render(result)
        #expect(markdown.contains("> ⚠️ Il microfono non è stato registrato"))
        #expect(markdown.range(of: "⚠️")!.lowerBound < markdown.range(of: "## Speaker Mapping")!.lowerBound)
    }

    @Test func levelOfSilenceAndTone() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)!
        buffer.frameLength = 4800
        #expect(buffer.level == 0)
        for index in 0..<4800 { buffer.floatChannelData![0][index] = Float(0.5 * sin(2 * .pi * 440 * Double(index) / 48_000)) }
        // RMS of a 0.5 sine is about -9 dB: high on the meter
        #expect(buffer.level > 0.8 && buffer.level < 0.9)
        for index in 0..<4800 { buffer.floatChannelData![0][index] *= 0.001 }
        #expect(buffer.level < 0.05)
    }
}
