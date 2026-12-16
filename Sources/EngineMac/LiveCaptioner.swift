import AVFoundation
import EngineCore
import Speech

/// Live captions for one audio track with Apple's on-device recognizer (SpeechAnalyzer).
///
/// The model runs in a system service, not in this app, so captions add almost no memory here.
/// They are only for following along: the final transcript still comes from the engine (Parakeet).
final class LiveCaptioner: @unchecked Sendable {
    /// Text of the sentence being spoken (`isFinal` false, it keeps changing) or a settled sentence.
    var onText: ((_ text: String, _ isFinal: Bool) -> Void)?

    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var targetFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var results: Task<Void, Never>?

    /// Prepares the recognizer (the first time macOS downloads the language model).
    func start(locale wanted: Locale) async throws {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) else { return }
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        targetFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await analyzer.start(inputSequence: stream)
        self.analyzer = analyzer
        input = continuation
        results = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    self?.onText?(String(result.text.characters), result.isFinal)
                }
            } catch {
                AppLog.write("live captions stopped: \(error.localizedDescription)")
            }
        }
    }

    /// Called from the capture queue with each audio buffer of the track.
    func append(_ sampleBuffer: CMSampleBuffer) {
        guard let input, let targetFormat, let buffer = sampleBuffer.pcmBuffer else { return }
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: targetFormat)
        }
        guard let converter, let converted = TrackWriter.convert(buffer, with: converter, to: targetFormat) else { return }
        input.yield(AnalyzerInput(buffer: converted))
    }

    func stop() async {
        input?.finish()
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        results?.cancel()
        analyzer = nil
        input = nil
    }
}
