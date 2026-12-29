import Foundation

/// A token as emitted by the speech model: a word starts with a space (or "▁").
public struct TimedToken: Sendable {
    public var token: String
    public var start: Double
    public var end: Double
    public var confidence: Float

    public init(token: String, start: Double, end: Double, confidence: Float = 1) {
        self.token = token
        self.start = start
        self.end = end
        self.confidence = confidence
    }
}

/// Joins sub-word tokens into words, using the leading-space convention of the model.
public func mergeTokensIntoWords(_ tokens: [TimedToken]) -> [Word] {
    var words: [Word] = []
    var current: Word?
    var confidences: [Float] = []

    func flush() {
        guard var word = current, !word.text.isEmpty else { return }
        word.confidence = confidences.reduce(0, +) / Float(max(confidences.count, 1))
        words.append(word)
    }

    for token in tokens {
        let startsWord = token.token.first.map { $0.isWhitespace || $0 == "▁" } ?? false
        let piece = token.token.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(["▁"]))
        if startsWord || current == nil {
            flush()
            current = Word(text: piece, start: token.start, end: token.end)
            confidences = [token.confidence]
        } else {
            current?.text += piece
            current?.end = token.end
            confidences.append(token.confidence)
        }
    }
    flush()
    return words
}

public enum SpeakerAssignment {
    case nearest
    /// With sparse voice samples a distant turn is unreliable. Keep ambiguous words on the track.
    case supported(maxGap: Double, fallback: String)
}

/// Words and turns are on the same track. Words arrive in chronological order.
public func assignSpeakers(
    words: [Word], turns: [SpeakerTurn], policy: SpeakerAssignment = .nearest
) -> [(word: Word, speaker: String)] {
    let turns = turns.sorted { $0.start < $1.start }
    let radius: Double
    let fallback: String?
    switch policy {
    case .nearest: (radius, fallback) = (30, nil)
    case let .supported(maxGap, label): (radius, fallback) = (max(0, maxGap), label)
    }
    guard !turns.isEmpty else { return words.map { ($0, fallback ?? "?") } }

    var first = 0  // turns before this index end before the current word starts
    return words.map { word in
        while first < turns.count - 1 && turns[first].end < word.start - radius { first += 1 }

        var best: (overlap: Double, distance: Double, speaker: String) = (0, .infinity, turns[first].speaker)
        var ambiguous = false
        var index = first
        while index < turns.count && turns[index].start <= word.end + radius {
            let turn = turns[index]
            let overlap = min(word.end, turn.end) - max(word.start, turn.start)
            let distance = max(turn.start - word.end, word.start - turn.end, 0)
            if fallback != nil {
                // A direct overlap takes priority over nearby turns. If two
                // different voices overlap, a word timestamp cannot separate them.
                if overlap > 0 && best.overlap == 0 { ambiguous = false }
                else if (overlap > 0) == (best.overlap > 0) && distance <= radius &&
                    best.distance <= radius && best.speaker != turn.speaker { ambiguous = true }
            }
            if overlap > best.overlap || (best.overlap <= 0 && overlap <= 0 && distance < best.distance) {
                best = (max(overlap, 0), distance, turn.speaker)
            }
            index += 1
        }
        if let fallback, ambiguous || best.distance > radius { return (word, fallback) }
        return (word, best.speaker)
    }
}

/// Groups words into utterances: a new one starts when the voice changes or after a long pause.
public func groupUtterances(_ labeled: [(word: Word, speaker: String)], maxPause: Double = 1.5) -> [Utterance] {
    var utterances: [Utterance] = []
    for (word, speaker) in labeled {
        if var last = utterances.last, last.speaker == speaker, word.start - last.end <= maxPause {
            last.text += " " + word.text
            last.end = word.end
            utterances[utterances.count - 1] = last
        } else {
            utterances.append(Utterance(speaker: speaker, start: word.start, end: word.end, text: word.text))
        }
    }
    return utterances
}

/// Merges consecutive utterances of the same voice into one paragraph, as in vidscribe's transcript.
public func consolidate(_ utterances: [Utterance]) -> [Utterance] {
    var paragraphs: [Utterance] = []
    for utterance in utterances {
        if var last = paragraphs.last, last.speaker == utterance.speaker {
            last.text += " " + utterance.text
            last.end = utterance.end
            paragraphs[paragraphs.count - 1] = last
        } else {
            paragraphs.append(utterance)
        }
    }
    return paragraphs
}

/// Names the voices from what the call app showed as speaking (Teams' border, Meet's badge).
///
/// A voice takes a name when that tile was lit in at least `minShare` of the moments it was talking
/// (and at least `minVotes` times), or, over a longer talk, in at least `leadShare` of them and twice as
/// often as any other name. Readings of one name (cut short, misread by a letter) count together.
/// Your own Teams tile carries no name label, so the voice that talks mostly while no named tile is lit
/// is the person recording: it gets `recorder`, if given.
///
/// In a two-person call Teams shows no border at all: once the recorder is known, the voice that
/// does most of the remaining talking is the only other person whose name stayed on screen.
///
/// With `recorderOnOwnTrack` the turns hold only the other people (the recorder is on the microphone track),
/// so the two-person rule applies directly.
public func nameVoices(
    turns: [SpeakerTurn], samples: [SpeakingSample], recorder: String? = nil, participants: [String] = [],
    recorderOnOwnTrack: Bool = false, minVotes: Int = 3, minShare: Double = 0.5, leadVotes: Int = 10,
    leadShare: Double = 0.4
) -> [String: VoiceName] {
    let unlit = "\u{0}"  // key for "no named tile lit"
    let canonical = canonicalNames(samples.compactMap(\.name))
    var votes: [String: [String: Int]] = [:]
    for sample in samples {
        guard let turn = turns.first(where: { $0.start <= sample.time && sample.time <= $0.end }) else { continue }
        votes[turn.speaker, default: [:]][sample.name.map { canonical[$0] ?? $0 } ?? unlit, default: 0] += 1
    }

    var result: [String: VoiceName] = [:]
    var recorderCandidates: [(voice: String, count: Int, observed: Int, share: Double)] = []
    for (voice, counts) in votes {
        let observed = counts.values.reduce(0, +)
        let named = counts.filter { $0.key != unlit }
        let runnerUp = named.values.sorted(by: >).dropFirst().first ?? 0
        if let (name, count) = named.max(by: { $0.value < $1.value }),
           count >= minVotes && Double(count) / Double(observed) >= minShare
            || count >= leadVotes && Double(count) / Double(observed) >= leadShare && count >= 2 * runnerUp {
            result[voice] = VoiceName(name: name, basis: .teamsBorder, votes: count, observed: observed)
            continue
        }
        let unlitCount = counts[unlit] ?? 0
        let share = Double(unlitCount) / Double(observed)
        if unlitCount >= minVotes, share >= minShare { recorderCandidates.append((voice, unlitCount, observed, share)) }
    }
    // "Talks while no named tile is lit" only identifies you if it sets one voice clearly apart:
    // in a two-person call no tile is ever lit, every voice qualifies, and nobody is picked
    let ranked = recorderCandidates.sorted { $0.share > $1.share }
    if !recorderOnOwnTrack, let recorder, let first = ranked.first,
       ranked.count == 1 || first.share - ranked[1].share >= 0.25 {
        result[first.voice] = VoiceName(name: recorder, basis: .recorder, votes: first.count, observed: first.observed)
    }

    // Only once the recorder is known can the remaining voice be the one other person on screen
    guard recorderOnOwnTrack || result.values.contains(where: { $0.basis == .recorder }) else { return result }
    let usedNames = Set(result.values.map(\.name))
    let others = Set(participants).subtracting(usedNames).subtracting([recorder].compactMap { $0 })
    var talk: [String: Double] = [:]
    for turn in turns where result[turn.speaker] == nil { talk[turn.speaker, default: 0] += turn.end - turn.start }
    let remaining = talk.values.reduce(0, +)
    if others.count == 1, let (voice, seconds) = talk.max(by: { $0.value < $1.value }), seconds >= 0.6 * remaining {
        result[voice] = VoiceName(name: others.first!, basis: .onlyParticipant, votes: 0, observed: 0)
    }
    return result
}

/// Maps every reading of a name to one spelling: the full name over a cut one ("Ferruccio B..."), the most
/// frequent over a misread ("Lucio Cavall", "Lunio Cavallin" → "Lucio Cavallin").
public func canonicalNames(_ names: [String]) -> [String: String] {
    let counts = Dictionary(names.map { ($0, 1) }, uniquingKeysWith: +)
    func isCut(_ name: String) -> Bool { name.hasSuffix("...") || name.hasSuffix("…") }
    let ordered = counts.keys.sorted { a, b in
        isCut(a) != isCut(b) ? !isCut(a) : counts[a]! != counts[b]! ? counts[a]! > counts[b]! : a < b
    }
    var spelling: [String: String] = [:]
    var chosen: [String] = []
    for name in ordered {
        if let same = chosen.first(where: { samePerson(name, $0) }) {
            spelling[name] = same
        } else {
            chosen.append(name)
            spelling[name] = name
        }
    }
    return spelling
}

/// Drops microphone words that are the call coming out of the speakers: without headphones the microphone
/// hears the others too, and the same word shows up on both tracks within a moment.
public func removeEcho(micWords: [Word], callWords: [Word], window: Double = 1.0, minimumRun: Int = 1) -> [Word] {
    func normalized(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }
    let call = callWords.map { (start: $0.start, text: normalized($0.text)) }
    // On a recording with unknown headphone use, require a matching phrase
    // on both ordered tracks. A simultaneous "yes" is not evidence of echo.
    if minimumRun > 1 {
        let mic = micWords.map { normalized($0.text) }
        var first = 0, index = 0, kept: [Word] = []
        while index < mic.count {
            let start = micWords[index].start
            while first < call.count && call[first].start < start - window { first += 1 }
            var candidate = first, longest = 0
            while candidate < call.count && call[candidate].start <= start + window {
                var length = 0
                while index + length < mic.count && candidate + length < call.count {
                    let i = index + length, j = candidate + length
                    let delay = micWords[i].start - call[j].start
                    // Leakage must trail playback with a roughly constant lag.
                    guard !mic[i].isEmpty, mic[i] == call[j].text,
                          delay >= 0.04, delay <= window,
                          abs(delay - (start - call[candidate].start)) <= 0.2,
                          length == 0 || micWords[i].start - micWords[i - 1].end < 1.2 else { break }
                    length += 1
                }
                longest = max(longest, length)
                candidate += 1
            }
            if longest >= minimumRun { index += longest }
            else { kept.append(micWords[index]); index += 1 }
        }
        return kept
    }
    return micWords.filter { word in
        let text = normalized(word.text)
        guard !text.isEmpty else { return true }
        return !call.contains { abs($0.start - word.start) <= window && $0.text == text }
    }
}

/// Turns of one known voice, built from its words: pauses longer than `maxPause` split the turns.
public func turnsFromWords(_ words: [Word], speaker: String, maxPause: Double = 1.5) -> [SpeakerTurn] {
    var turns: [SpeakerTurn] = []
    for word in words.sorted(by: { $0.start < $1.start }) {
        if var last = turns.last, word.start - last.end <= maxPause {
            last.end = max(last.end, word.end)
            turns[turns.count - 1] = last
        } else {
            turns.append(SpeakerTurn(speaker: speaker, start: word.start, end: word.end))
        }
    }
    return turns
}

/// Completes names that Teams cut short in small tiles ("Dirk VAN...") with a full name read elsewhere
/// on screen that starts the same way; leaves the name as it is when there is no single match.
public func completeTruncatedNames(_ names: [String: VoiceName], using fullNames: [String]) -> [String: VoiceName] {
    names.mapValues { voice in
        var prefix = voice.name.trimmingCharacters(in: .whitespaces)
        guard prefix.hasSuffix("...") || prefix.hasSuffix("…") else { return voice }
        while let last = prefix.last, last == "." || last == "…" || last == " " { prefix.removeLast() }
        let matches = Set(fullNames.filter { $0.lowercased().hasPrefix(prefix.lowercased()) && $0.count > prefix.count })
        guard matches.count == 1, let full = matches.first else { return voice }
        var completed = voice
        completed.name = full
        return completed
    }
}

/// Formats seconds as MM:SS (or H:MM:SS past one hour).
public func formatTimestamp(_ seconds: Double) -> String {
    let total = Int(max(seconds, 0))
    let (h, m, s) = (total / 3600, total % 3600 / 60, total % 60)
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
}

/// Parses "MM:SS", "HH:MM:SS" or plain seconds.
public func parseTime(_ text: String) -> Double? {
    let parts = text.split(separator: ":").map { Double($0) }
    guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
    return parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
}
