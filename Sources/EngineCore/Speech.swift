import Foundation

/// The engine supplies a mono 16 kHz WAV file. Adapters return timings in seconds.
public protocol Transcriber: Sendable {
    func transcribe(wav: URL) async throws -> [Word]
}

public protocol Diarizer: Sendable {
    func diarize(wav: URL, speakers: Int?) async throws -> Diarization
}

/// "Who spoke when", and how each voice sounds.
public struct Diarization: Sendable {
    public var turns: [SpeakerTurn]
    /// One print per voice (256 numbers about its timbre), for the voice library
    public var prints: [String: [Float]]

    public init(turns: [SpeakerTurn] = [], prints: [String: [Float]] = [:]) {
        self.turns = turns
        self.prints = prints
    }
}
