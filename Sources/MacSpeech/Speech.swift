import EngineCore
import FluidAudio
import Foundation

/// Speech-to-text with Parakeet v3 on the Neural Engine (25 European languages, detected automatically).
public struct FluidSpeech: EngineCore.Transcriber, EngineCore.Diarizer {
    public init() {}

    public func transcribe(wav: URL) async throws -> [Word] {
        let version = AsrModelVersion.v3
        let models = try await AsrModels.downloadAndLoad(version: version)
        let config = ASRConfig(
            tdtConfig: TdtConfig(blankId: version.blankId),
            encoderHiddenSize: version.encoderHiddenSize
        )
        let manager = AsrManager(config: config)
        try await manager.loadModels(models)
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(wav, decoderState: &state)
        await manager.cleanup()

        let tokens = (result.tokenTimings ?? []).map {
            TimedToken(token: $0.token, start: $0.startTime, end: $0.endTime, confidence: $0.confidence)
        }
        return mergeTokensIntoWords(tokens)
    }

    /// Offline pyannote-community pipeline converted for the Neural Engine.
    public func diarize(wav: URL, speakers: Int? = nil) async throws -> Diarization {
        var config = OfflineDiarizerConfig()
        if let speakers { config = config.withSpeakers(exactly: speakers) }
        let manager = OfflineDiarizerManager(config: config)
        try await manager.prepareModels()
        let result = try await manager.process(wav)
        let turns = result.segments
            .map { SpeakerTurn(speaker: $0.speakerId, start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds)) }
            .sorted { $0.start < $1.start }
        return Diarization(turns: turns, prints: result.speakerDatabase ?? [:])
    }
}
