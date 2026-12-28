import Foundation

/// The kind of track a voice was heard on. A clean microphone, a call played by Teams or Meet, and a recording
/// that mixes both sound different enough to change the print, so prints are compared only with compatible ones.
public enum TrackKind: String, Codable, Sendable {
    /// The recorder's own microphone (mic.m4a)
    case microphone
    /// The others, as the call app plays them (call.m4a)
    case call
    /// Everything in one track (OBS recordings, videos loaded by hand)
    case mixed

    /// The others reach a call track and a mixed recording the same way, through the call app;
    /// a clean microphone is only like another clean microphone.
    public func matches(_ other: TrackKind) -> Bool {
        self == other || (self != .microphone && other != .microphone)
    }
}

/// One voice as the diarizer describes it: 256 numbers about how it sounds (timbre, not words).
public struct Voiceprint: Codable, Equatable, Sendable {
    public var vector: [Float]
    public var kind: TrackKind
    /// Seconds of speech it was computed from
    public var seconds: Double
    /// Day of the recording (yyyy-MM-dd)
    public var date: String
    /// The recording it comes from (its folder or file name): one print per person per recording
    public var source: String

    public init(vector: [Float], kind: TrackKind, seconds: Double, date: String, source: String) {
        self.vector = vector
        self.kind = kind
        self.seconds = seconds
        self.date = date
        self.source = source
    }
}

public struct KnownVoice: Codable, Equatable, Sendable {
    public var name: String
    public var prints: [Voiceprint]
}

/// The people whose voice notchscribe has learned, a few prints each. Only numbers, no audio, and only on this
/// Mac: voiceprints are biometric data, so they never go to the vault, the notes or Claude.
public struct VoiceLibrary: Codable, Equatable, Sendable {
    /// Measured on ten real recordings (29/10/2026): the same person in different calls scored 0.74-0.97,
    /// different people at most 0.57; 0.65 with a clear lead named 16 of 17 voices and none wrongly.
    public static let minimumSimilarity = 0.65
    public static let minimumLead = 0.15
    public static let maxPrints = 20
    /// Shorter talks give unreliable prints: not learned, and not matched
    public static let secondsToLearn = 60.0
    public static let secondsToMatch = 15.0

    public var voices: [KnownVoice]
    /// Names fixed by hand, wrong → right ("Conti Silvio" → "Silvio Conti"): the screen keeps showing the wrong
    /// one, and the engine writes the right one instead
    public var corrections: [String: String]

    public init(voices: [KnownVoice] = [], corrections: [String: String] = [:]) {
        self.voices = voices
        self.corrections = corrections
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        voices = try container.decode([KnownVoice].self, forKey: .voices)
        // Libraries saved before corrections existed
        corrections = try container.decodeIfPresent([String: String].self, forKey: .corrections) ?? [:]
    }

    /// `~/Library/Application Support/notchscribe/voci.json`, or `$NOTCHSCRIBE_VOICES` (for trying things out).
    public static var defaultURL: URL { UserFolders.current.voices }

    public static func load(from url: URL = defaultURL) -> VoiceLibrary {
        guard let data = try? Data(contentsOf: url), let library = try? JSONDecoder().decode(VoiceLibrary.self, from: data)
        else { return VoiceLibrary() }
        return library
    }

    /// Readable by this user only.
    public func save(to url: URL = defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
        #if !os(Windows)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #endif
    }

    /// Adds a print, replacing the one from the same recording; past the limit keeps the longest, then the newest.
    /// Another spelling of a known name (cut short, misread by a letter) goes to the same person, under the full name.
    public mutating func learn(_ name: String, _ print: Voiceprint) {
        var print = print
        print.vector = normalized(print.vector)
        guard let index = voices.firstIndex(where: { $0.name == name || samePerson($0.name, name) }) else {
            voices.append(KnownVoice(name: name, prints: [print]))
            voices.sort { $0.name < $1.name }
            return
        }
        if Self.isCut(voices[index].name) && !Self.isCut(name) { voices[index].name = name }
        var prints = voices[index].prints.filter { $0.source != print.source } + [print]
        if prints.count > Self.maxPrints {
            prints = Array(prints.sorted { ($0.seconds, $0.date) > ($1.seconds, $1.date) }.prefix(Self.maxPrints))
        }
        voices[index].prints = prints
    }

    static func isCut(_ name: String) -> Bool { name.hasSuffix("...") || name.hasSuffix("…") }

    /// Gives a person their right name, or merges them into the person already known by it. The old name becomes
    /// a correction, so the next recordings write the new one even when the screen shows the old one.
    @discardableResult
    public mutating func rename(_ name: String, to newName: String) -> Bool {
        let newName = newName.trimmingCharacters(in: .whitespaces)
        guard !newName.isEmpty, newName != name, let index = voices.firstIndex(where: { $0.name == name }) else {
            return false
        }
        let moved = voices.remove(at: index)
        if let other = voices.firstIndex(where: { $0.name == newName }) {
            // The same person under two names: one print per recording, the longest ones first
            var prints = voices[other].prints
            for print in moved.prints where !prints.contains(where: { $0.source == print.source }) { prints.append(print) }
            voices[other].prints = Array(
                prints.sorted { ($0.seconds, $0.date) > ($1.seconds, $1.date) }.prefix(Self.maxPrints))
        } else {
            voices.append(KnownVoice(name: newName, prints: moved.prints))
            voices.sort { $0.name < $1.name }
        }
        for (wrong, right) in corrections where right == name { corrections[wrong] = newName }
        corrections[name] = newName
        corrections[newName] = nil
        return true
    }

    /// The name to write for one read on screen: corrected by hand if it was, also when the screen misreads
    /// the wrong name by a letter or cuts it short.
    public func corrected(_ name: String) -> String {
        if let right = corrections[name] { return right }
        return corrections.first { samePerson($0.key, name) }?.value ?? name
    }

    /// A list of names corrected, without the doubles a correction can create.
    public func corrected(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.map(corrected).filter { seen.insert($0).inserted }
    }

    @discardableResult
    public mutating func forget(_ name: String) -> Bool {
        let before = voices.count
        voices.removeAll { $0.name == name }
        return voices.count < before
    }

    /// How much a voice sounds like each known person (against the average of their compatible prints), best first.
    public func similarities(to vector: [Float], kind: TrackKind) -> [(name: String, similarity: Double)] {
        let voice = normalized(vector)
        return voices.compactMap { known -> (name: String, similarity: Double)? in
            let prints = known.prints.filter { $0.kind.matches(kind) }.map(\.vector)
            guard !prints.isEmpty else { return nil }
            let average = normalized(prints.dropFirst().reduce(prints[0]) { zip($0, $1).map(+) })
            return (known.name, cosine(voice, average))
        }
        .sorted { $0.similarity > $1.similarity }
    }

    /// Learns the voices named with certainty: by the screen, by the recorder's own microphone, or checked by hand
    /// (importing past recordings). Names guessed
    /// from the content or by the library itself, and voices the library doubts, are never learned, so a
    /// mistake cannot feed on itself. Returns the names learned.
    public mutating func learn(
        from recognition: VoiceRecognition, prints: [String: [Float]], seconds: [String: Double], kind: TrackKind,
        source: String, date: String
    ) -> [String] {
        var learned: [String] = []
        for (voice, named) in recognition.names where [.teamsBorder, .ownMicrophone, .checkedByHand].contains(named.basis) {
            guard !recognition.doubtful.contains(voice), let vector = prints[voice], let talk = seconds[voice],
                  talk >= Self.secondsToLearn
            else { continue }
            let trackKind: TrackKind = named.basis == .ownMicrophone ? .microphone : kind
            learn(named.name, Voiceprint(vector: vector, kind: trackKind, seconds: talk, date: date, source: source))
            learned.append(named.name)
        }
        return learned.sorted()
    }
}

/// The names after the library had its say, and what it found odd.
public struct VoiceRecognition: Sendable {
    public var names: [String: VoiceName]
    /// For the top of the transcript: names the voice contradicts
    public var warnings: [String]
    /// Voices whose screen name the library doubts: not learned
    public var doubtful: Set<String>

    public init(names: [String: VoiceName], warnings: [String], doubtful: Set<String>) {
        self.names = names
        self.warnings = warnings
        self.doubtful = doubtful
    }
}

/// Names the voices the screen left anonymous, from the library.
///
/// A voice takes a known name only if it sounds like that person (`VoiceLibrary.minimumSimilarity`) clearly
/// more than like anyone else (`minimumLead`), talked long enough for its print to be reliable, and the name
/// is not already someone else's in this recording. The screen always wins: a voice it named keeps the name,
/// but when it sounds much more like another known person the transcript says so instead of choosing.
public func recognizeVoices(
    names: [String: VoiceName], prints: [String: [Float]], seconds: [String: Double], kind: TrackKind,
    library: VoiceLibrary
) -> VoiceRecognition {
    // Names corrected by hand first: the screen may still show the wrong spelling
    let names = names.mapValues { named -> VoiceName in
        var named = named
        named.name = library.corrected(named.name)
        return named
    }
    var result = VoiceRecognition(names: names, warnings: [], doubtful: [])
    var candidates: [(voice: String, name: String, similarity: Double)] = []
    for (voice, vector) in prints.sorted(by: { $0.key < $1.key }) where (seconds[voice] ?? 0) >= VoiceLibrary.secondsToMatch {
        let ranked = library.similarities(to: vector, kind: kind)
        guard let best = ranked.first else { continue }
        if let named = names[voice] {
            if best.name != named.name, best.similarity >= 0.75,
               let own = ranked.first(where: { $0.name == named.name }), best.similarity - own.similarity >= 0.25 {
                result.doubtful.insert(voice)
                result.warnings.append(
                    "Voice \(voice) is marked as \(named.name), but sounds like \(best.name) (similarity "
                        + "\(decimal(best.similarity)) against \(decimal(own.similarity))): maybe a mix-up, to be checked.")
            }
            continue
        }
        let runnerUp = ranked.dropFirst().first?.similarity ?? 0
        if best.similarity >= VoiceLibrary.minimumSimilarity, best.similarity - runnerUp >= VoiceLibrary.minimumLead {
            candidates.append((voice, best.name, best.similarity))
        }
    }
    // The most certain first, and never the same name for two voices
    var used = Set(names.values.map(\.name))
    for candidate in candidates.sorted(by: { $0.similarity > $1.similarity }) where !used.contains(candidate.name) {
        result.names[candidate.voice] = VoiceName(
            name: candidate.name, basis: .voiceprint, votes: 0, observed: 0, similarity: candidate.similarity)
        used.insert(candidate.name)
    }
    return result
}

/// "0.88", as the transcript writes numbers.
func decimal(_ value: Double) -> String {
    String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
}

func normalized(_ vector: [Float]) -> [Float] {
    let length = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
    return length > 0 ? vector.map { $0 / length } : vector
}

func cosine(_ a: [Float], _ b: [Float]) -> Double {
    guard a.count == b.count else { return 0 }
    return Double(zip(a, b).reduce(0) { $0 + $1.0 * $1.1 })
}

/// A stretch of time said by someone with a name, from a transcript or from the engine's own turns.
public struct NamedStretch: Equatable, Sendable {
    public var name: String
    public var start: Double
    public var end: Double

    public init(name: String, start: Double, end: Double) {
        self.name = name
        self.start = start
        self.end = end
    }
}

/// The named paragraphs of a transcript checked by hand (`**Name** [MM:SS → MM:SS]`, as transcript.md writes them).
/// Anonymous labels ("Voce 1", "SPEAKER_00", "?") are skipped.
public func namedStretches(fromTranscript markdown: String) -> [NamedStretch] {
    let pattern = try! NSRegularExpression(pattern: #"^\*\*([^*]+)\*\* \[([0-9:]+) → ([0-9:]+)\]"#, options: .anchorsMatchLines)
    return pattern.matches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown)).compactMap { match in
        let part = { (i: Int) in String(markdown[Range(match.range(at: i), in: markdown)!]) }
        let name = part(1).trimmingCharacters(in: .whitespaces)
        guard looksLikePersonName(name), let start = parseTime(part(2)), let end = parseTime(part(3)) else { return nil }
        return NamedStretch(name: name, start: start, end: end)
    }
}

/// The engine's own turns (engine.json), named as the transcript's Speaker Mapping says now: exact to the
/// hundredth of a second, so also voices that speak in short bits (the transcript rounds them to whole seconds).
public func namedStretches(turns: [SpeakerTurn], table: [String: String]) -> [NamedStretch] {
    turns.compactMap { turn in
        guard let name = table[turn.speaker], looksLikePersonName(name) else { return nil }
        return NamedStretch(name: name, start: turn.start, end: turn.end)
    }
}

/// Names the diarizer's voices from stretches whose names were checked by hand: each voice takes the name holding
/// most of its time, if that name covers at least 60 % of the named time and 20 seconds.
public func namesFromStretches(_ named: [NamedStretch], turns: [SpeakerTurn]) -> [String: VoiceName] {
    var result: [String: VoiceName] = [:]
    for (voice, voiceTurns) in Dictionary(grouping: turns, by: \.speaker) {
        var overlap: [String: Double] = [:]
        for turn in voiceTurns {
            for line in named {
                let shared = min(turn.end, line.end) - max(turn.start, line.start)
                if shared > 0 { overlap[line.name, default: 0] += shared }
            }
        }
        let total = overlap.values.reduce(0, +)
        guard let best = overlap.max(by: { $0.value < $1.value }), best.value >= 0.6 * total, best.value >= 20 else { continue }
        result[voice] = VoiceName(name: best.key, basis: .checkedByHand, votes: 0, observed: 0)
    }
    return result
}

/// Names the diarizer's voices from a transcript whose names were checked by hand.
public func namesFromTranscript(_ markdown: String, turns: [SpeakerTurn]) -> [String: VoiceName] {
    namesFromStretches(namedStretches(fromTranscript: markdown), turns: turns)
}
