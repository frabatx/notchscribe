import Foundation

/// A transcribed word, with times in seconds from the start of the processed audio.
public struct Word: Codable, Equatable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double
    public var confidence: Float

    public init(text: String, start: Double, end: Double, confidence: Float = 1) {
        self.text = text
        self.start = start
        self.end = end
        self.confidence = confidence
    }
}

/// A stretch of time that the diarizer attributes to one voice.
public struct SpeakerTurn: Codable, Equatable, Sendable {
    public var speaker: String
    public var start: Double
    public var end: Double

    public init(speaker: String, start: Double, end: Double) {
        self.speaker = speaker
        self.start = start
        self.end = end
    }
}

/// Consecutive words spoken by the same voice.
public struct Utterance: Codable, Equatable, Sendable {
    public var speaker: String
    public var start: Double
    public var end: Double
    public var text: String

    public init(speaker: String, start: Double, end: Double, text: String) {
        self.speaker = speaker
        self.start = start
        self.end = end
        self.text = text
    }
}

/// A screenshot kept because the screen changed, with the text read from it.
public struct Frame: Codable, Sendable {
    public var time: Double
    public var file: String  // path relative to the output folder
    public var lines: [String]
    /// The largest text on screen, usually the slide or window title
    public var headlines: [String]

    public init(time: Double, file: String, lines: [String], headlines: [String] = []) {
        self.time = time
        self.file = file
        self.lines = lines
        self.headlines = headlines
    }
}

/// One look at Teams' "is speaking" border: the highlighted name, or nil when no named tile was lit.
public struct SpeakingSample: Codable, Equatable, Sendable {
    public var time: Double
    public var name: String?

    public init(time: Double, name: String?) {
        self.time = time
        self.name = name
    }
}

/// How a diarizer voice was matched to a name.
public struct VoiceName: Codable, Equatable, Sendable {
    public enum Basis: String, Codable, Sendable {
        /// The tile with this name was shown as speaking while the voice talked (Teams border or Meet badge;
        /// the name stays for the files already written)
        case teamsBorder
        /// No named tile was lit while the voice talked: your own tile has no label, so it is you
        case recorder
        /// The only voice left and the only other person whose name stayed on screen (two-person calls)
        case onlyParticipant
        /// Recorded on the recorder's own microphone track: certain
        case ownMicrophone
        /// A channel label for system output when a voice could not be separated.
        case systemAudio
        /// Sounds like a person in the voice library (`similarity` says how much)
        case voiceprint
        /// From a transcript whose names were checked by hand (importing past recordings into the voice library)
        case checkedByHand
        /// The voice that talks most into the recorder's microphone, in a meeting in person where the library does
        /// not know the recorder's voice yet: probably the recorder, to be checked, never learned
        case mostOnMicrophone
    }

    public var name: String
    public var basis: Basis
    /// Observations supporting the name, out of all observations during the voice's turns
    public var votes: Int
    public var observed: Int
    /// With `.voiceprint`: how much the voice sounds like the known person (1 = the same)
    public var similarity: Double?

    public init(name: String, basis: Basis, votes: Int, observed: Int, similarity: Double? = nil) {
        self.name = name
        self.basis = basis
        self.votes = votes
        self.observed = observed
        self.similarity = similarity
    }
}
