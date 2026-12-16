import AVFoundation

/// One audio track written as AAC, timed from the shared start of the recording so the tracks line up.
///
/// Every buffer is first turned into one fixed format (48 kHz Float32). Microphones differ: a Bluetooth
/// headset in call mode sends 24 or 16 kHz mono, which the AAC encoder refuses at speech bit rates (the file
/// stayed empty), and switching microphone mid-call changes the format, which the writer would keep reading
/// with the old one (sped-up or slowed-down audio from then on).
public final class TrackWriter {
    public static let sampleRate = 48_000.0

    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let format: AVAudioFormat
    private var converter: AVAudioConverter?
    /// Where the next converted piece goes: resampling holds back a few samples, so pieces follow each other
    /// instead of taking the source times, which would make them overlap or leave tiny gaps
    private var nextTime: CMTime?
    /// Writes silence instead of the sound, keeping the time (the recorder turned the microphone off)
    public var silenced = false

    public init(url: URL, channels: Int, start: CMTime) throws {
        format = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: AVAudioChannelCount(channels))!
        writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
        input = AVAssetWriterInput(
            mediaType: .audio,
            outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: Self.sampleRate,
                AVNumberOfChannelsKey: channels,
                AVEncoderBitRateKey: 96_000 * channels,
            ],
            sourceFormatHint: format.formatDescription)
        input.expectsMediaDataInRealTime = true
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: start)
    }

    /// Why the file can no longer be written, if that happened.
    public var failure: String? {
        writer.status == .failed ? writer.error?.localizedDescription ?? "unknown error" : nil
    }

    public func append(_ sampleBuffer: CMSampleBuffer) {
        guard writer.status == .writing, let source = sampleBuffer.pcmBuffer else { return }
        if converter?.inputFormat != source.format {
            converter = AVAudioConverter(from: source.format, to: format)
            converter?.downmix = true
            nextTime = nil
        }
        guard let converter, let converted = Self.convert(source, with: converter, to: format) else { return }
        if silenced, let channels = converted.floatChannelData {
            for channel in 0..<Int(format.channelCount) {
                channels[channel].update(repeating: 0, count: Int(converted.frameLength))
            }
        }

        let sourceTime = sampleBuffer.presentationTimeStamp
        var time = nextTime ?? sourceTime
        // A real jump in the source (dropped audio, device change) is followed, not smoothed over
        if abs(CMTimeGetSeconds(CMTimeSubtract(sourceTime, time))) > 0.1 { time = sourceTime }
        nextTime = CMTimeAdd(time, CMTime(value: CMTimeValue(converted.frameLength), timescale: CMTimeScale(Self.sampleRate)))
        if let output = converted.sampleBuffer(at: time), input.isReadyForMoreMediaData { input.append(output) }
    }

    public func finish() async {
        guard writer.status == .writing else { return }
        input.markAsFinished()
        await writer.finishWriting()
    }

    /// Converts one buffer as it arrives: the converter keeps what it cannot hand out yet for the next call.
    public static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var delivered = false
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            if delivered {
                status.pointee = .noDataNow
                return nil
            }
            delivered = true
            status.pointee = .haveData
            return buffer
        }
        return error == nil && converted.frameLength > 0 ? converted : nil
    }
}

extension CMSampleBuffer {
    /// The audio of a capture buffer as PCM, in whatever format it came.
    public var pcmBuffer: AVAudioPCMBuffer? {
        guard let description = formatDescription,
              let stream = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              let format = AVAudioFormat(streamDescription: stream)
        else { return nil }
        let frames = AVAudioFrameCount(numSamples)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            self, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
        return status == noErr ? buffer : nil
    }
}

extension AVAudioPCMBuffer {
    /// The buffer as a sample buffer starting at `time`, ready for AVAssetWriter.
    public func sampleBuffer(at time: CMTime) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(format.sampleRate)), presentationTimeStamp: time,
            decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreate(
                allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
                formatDescription: format.formatDescription, sampleCount: CMItemCount(frameLength),
                sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil,
                sampleBufferOut: &sample) == noErr,
              let sample,
              CMSampleBufferSetDataBufferFromAudioBufferList(
                sample, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0,
                bufferList: audioBufferList) == noErr
        else { return nil }
        return sample
    }
}

extension AVAudioPCMBuffer {
    /// How loud the buffer is, for a level meter: 0 at -60 dB or less, 1 at full scale (RMS of the first channel).
    /// Non-float audio counts as silence.
    public var level: Float {
        guard let channel = floatChannelData?[0], frameLength > 0 else { return 0 }
        let step = format.isInterleaved ? Int(format.channelCount) : 1
        let count = Int(frameLength)
        var sum: Float = 0
        for index in Swift.stride(from: 0, to: count * step, by: step) { sum += channel[index] * channel[index] }
        let rms = (sum / Float(count)).squareRoot()
        guard rms > 0 else { return 0 }
        return min(max((20 * log10(rms) + 60) / 60, 0), 1)
    }
}
