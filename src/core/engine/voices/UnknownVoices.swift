import Foundation

/// A voice of a recording that nobody named, with its print: the same stranger heard in several recordings can
/// then be shown once and named once.
public struct UnknownVoice: Codable, Equatable, Sendable {
    /// The recording's folder
    public var recording: String
    /// The engine's label in that recording ("S2", "M1")
    public var label: String
    public var kind: TrackKind
    /// Seconds of speech the print comes from
    public var seconds: Double
    /// Day of the recording (yyyy-MM-dd)
    public var date: String
    public var vector: [Float]

    public init(recording: String, label: String, kind: TrackKind, seconds: Double, date: String, vector: [Float]) {
        self.recording = recording
        self.label = label
        self.kind = kind
        self.seconds = seconds
        self.date = date
        self.vector = vector
    }

    public var key: String { "\(recording)|\(label)" }
}

/// The voices still without a name, beside the voice library and as private as it: only numbers, only on this
/// Mac, only from recordings made with the voice library on.
public struct UnknownVoices: Codable, Equatable, Sendable {
    public var voices: [UnknownVoice]
    /// Voices the recorder said not to propose again (noise, someone never to be named), as `UnknownVoice.key`
    public var ignored: [String]

    public init(voices: [UnknownVoice] = [], ignored: [String] = []) {
        self.voices = voices
        self.ignored = ignored
    }

    /// `voci-sconosciute.json` next to the voice library (so `$NOTCHSCRIBE_VOICES` moves both, for trying things out).
    public static var defaultURL: URL { location(beside: VoiceLibrary.defaultURL) }

    package static func location(beside library: URL) -> URL {
        library.deletingLastPathComponent().appendingPathComponent("voci-sconosciute.json")
    }

    public static func load(from url: URL = defaultURL) -> UnknownVoices {
        read(from: url).store
    }

    /// The store, without the prints of the voices not to propose again: version 1.0 kept them beside the key, and
    /// they could never be shown nor deleted. `hadIgnoredPrints`: the file still holds some, to be saved without them.
    public static func read(from url: URL = defaultURL) -> (store: UnknownVoices, hadIgnoredPrints: Bool) {
        guard let data = try? Data(contentsOf: url), var store = try? JSONDecoder().decode(UnknownVoices.self, from: data)
        else { return (UnknownVoices(), false) }
        let skipped = Set(store.ignored)
        let before = store.voices.count
        store.voices.removeAll { skipped.contains($0.key) }
        return (store, store.voices.count != before)
    }

    public func save(to url: URL = defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
        #if !os(Windows)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #endif
    }

    /// The voices of one recording, as its last processing found them (none: the recording is forgotten here). The
    /// ones the recorder said not to propose again are not kept: their prints were deleted, and stay so.
    public mutating func replace(recording: String, with found: [UnknownVoice]) {
        let skipped = Set(ignored)
        voices.removeAll { $0.recording == recording }
        voices += found.filter { !skipped.contains($0.key) }
    }

    /// Named, or not to be proposed again.
    public mutating func remove(_ keys: Set<String>) {
        voices.removeAll { keys.contains($0.key) }
    }

    /// Not to be proposed again: only the key stays (so the voice is not collected again), the print is deleted.
    public mutating func ignore(_ keys: Set<String>) {
        ignored = Array(Set(ignored).union(keys)).sorted()
        remove(keys)
    }

    /// The labels of a recording already dealt with here: kept with their print, or not to be proposed again.
    /// `voices --collect` does not separate the voices of a recording again for these.
    public func labels(of recording: String) -> Set<String> {
        let prefix = recording + "|"
        return Set(voices.filter { $0.recording == recording }.map(\.label))
            .union(ignored.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) })
    }

    /// Deletes the prints of the recordings no longer on this Mac (deleted, or moved to the Trash): they could never
    /// be shown again, nor deleted from People & voices. The keys not to propose again stay (no print in them: a
    /// recording on a disk not connected now must not propose them again when it comes back). True if a print went.
    public mutating func forgetMissingRecordings(exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Bool {
        let before = voices.count
        voices.removeAll { !exists($0.recording) }
        return voices.count != before
    }

    /// Deletes the prints of a recording's voices that have a name in its transcript now (written by hand in
    /// transcript.md): only the voices still anonymous there ("Voice N") keep theirs, as `voices --collect` would
    /// keep them. A transcript without the Speaker Mapping tells nothing. True if a print went.
    public mutating func forgetNamed(in recording: String, transcript markdown: String) -> Bool {
        let table = voiceTable(markdown)
        guard !table.isEmpty else { return false }
        let anonymous = Set(table.filter { $0.value.hasPrefix("Voice ") || $0.value.hasPrefix("Voce ") }.keys)
        let before = voices.count
        voices.removeAll { $0.recording == recording && !anonymous.contains($0.label) }
        return voices.count != before
    }

    /// The prints `forgetMissingRecordings` and `forgetNamed` would delete, found without deleting them: a clean-up
    /// in the background finds them on its copy, then they are removed (`remove`) from the store read again right
    /// before saving, so a voice ignored or named meanwhile is not brought back by the older copy.
    /// `transcript`: the transcript.md of a recording, nil when it can't be read.
    public func printsToForget(
        exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }, transcript: (String) -> String?
    ) -> Set<String> {
        var copy = self
        _ = copy.forgetMissingRecordings(exists: exists)
        for recording in Set(copy.voices.map(\.recording)) {
            guard let markdown = transcript(recording) else { continue }
            _ = copy.forgetNamed(in: recording, transcript: markdown)
        }
        return Set(voices.map(\.key)).subtracting(copy.voices.map(\.key))
    }

    public var proposable: [UnknownVoice] {
        let skipped = Set(ignored)
        return voices.filter { !skipped.contains($0.key) }
    }
}

/// Voices that sound like the same person, most talkative group first.
///
/// Each voice, from the one that talked most, joins the group whose average it is closest to, if at least
/// `minimum` (a person across calls scored 0.74-0.97 in the library, two different people at most 0.57); else it
/// starts a group. Against the average, not against any member: one borderline voice cannot chain two people.
/// A microphone print is only compared with microphone prints, as in the library.
public func groupVoices(_ voices: [UnknownVoice], minimum: Double = 0.68) -> [[UnknownVoice]] {
    var groups: [(members: [UnknownVoice], sum: [Float], kind: TrackKind)] = []
    for voice in voices.sorted(by: { ($0.seconds, $1.key) > ($1.seconds, $0.key) }) {
        let vector = normalized(voice.vector)
        let best = groups.indices
            .filter { groups[$0].kind.matches(voice.kind) && groups[$0].sum.count == vector.count }
            .map { (index: $0, similarity: cosine(vector, normalized(groups[$0].sum))) }
            .max { $0.similarity < $1.similarity }
        if let best, best.similarity >= minimum {
            groups[best.index].members.append(voice)
            groups[best.index].sum = zip(groups[best.index].sum, vector).map(+)
        } else {
            groups.append(([voice], vector, voice.kind))
        }
    }
    return groups.map(\.members)
        .sorted { $0.reduce(0) { $0 + $1.seconds } > $1.reduce(0) { $0 + $1.seconds } }
}

/// The known person a group sounds most like, if somewhat (from 0.5): a hint for "Chi è?", never a name.
public func closestKnown(to voices: [UnknownVoice], library: VoiceLibrary, from minimum: Double = 0.5)
    -> (name: String, similarity: Double)?
{
    guard let first = voices.first else { return nil }
    let sum = voices.dropFirst().reduce(normalized(first.vector)) { zip($0, normalized($1.vector)).map(+) }
    guard let best = library.similarities(to: sum, kind: first.kind).first, best.similarity >= minimum else { return nil }
    return best
}

/// Which voice of an old run each voice of a new diarization of the same track is: the one it overlaps most in
/// time. Two new voices never take the same old one (the bigger overlap wins).
public func matchVoices(_ new: [SpeakerTurn], to old: [SpeakerTurn]) -> [String: String] {
    var overlap: [String: [String: Double]] = [:]
    for turn in new {
        for previous in old {
            let shared = min(turn.end, previous.end) - max(turn.start, previous.start)
            if shared > 0 { overlap[turn.speaker, default: [:]][previous.speaker, default: 0] += shared }
        }
    }
    let pairs = overlap.flatMap { voice, olds in olds.map { (new: voice, old: $0.key, seconds: $0.value) } }
        .sorted { ($0.seconds, $1.new) > ($1.seconds, $0.new) }
    var result: [String: String] = [:]
    var taken = Set<String>()
    for pair in pairs where result[pair.new] == nil && !taken.contains(pair.old) {
        result[pair.new] = pair.old
        taken.insert(pair.old)
    }
    return result
}
