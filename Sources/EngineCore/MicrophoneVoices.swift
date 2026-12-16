import Foundation

/// Labels of the voices on the recorder's microphone track ("M1", "M2"…), to tell them from the call's.
public let microphoneVoicePrefix = "M"

public func isMicrophoneVoice(_ label: String) -> Bool {
    label.hasPrefix(microphoneVoicePrefix) && Int(label.dropFirst(microphoneVoicePrefix.count)) != nil
}

/// Names the voices heard on the recorder's own microphone. Usually it is only the recorder, but in a meeting in
/// person, or with a colleague beside you, other people speak into it too: each voice is the recorder, someone in
/// the voice library, or a stranger left anonymous ("Voice N").
///
/// 1. Voices that sound like the recorder are the recorder, against any of their prints: their voice in mixed
///    recordings came through a microphone too (measured on 29/10: 0.90-0.94). Two of them happen when the
///    microphone changes during the meeting. The loudest one, in a call or when it is the only voice, is learned.
/// 2. If none does and the library cannot judge (it does not know the recorder yet, or the voice is too short),
///    in a call or with one voice only the loudest voice is the recorder, as it always was.
/// 3. Otherwise the loudest voice is probably the recorder: said in the transcript, never learned. Not in person
///    when it clearly sounds like someone else (below `notTheRecorder`): then it stays a stranger.
/// 4. In a call, voices too short to compare (a laugh, a curse: 6 seconds on 29/10) stay the recorder's, as before.
/// 5. The others are someone the library knows from a microphone, or strangers: a warning says they are not the
///    recorder (someone nearby, or background noise, often heard as broken phrases: 1-1.4 min on 29/10).
public func nameMicrophoneVoices(
    prints: [String: [Float]], seconds: [String: Double], recorder: String, isCall: Bool, library: VoiceLibrary
) -> VoiceRecognition {
    let voices = Set(seconds.keys).union(prints.keys)
    guard let loudest = voices.max(by: { (seconds[$0] ?? 0, $1) < (seconds[$1] ?? 0, $0) }) else {
        return VoiceRecognition(names: [:], warnings: [], doubtful: [])
    }
    let me = library.corrected(recorder)
    let knowsMe = library.voices.contains { $0.name == me }
    let likeMe = { (voice: String) -> Double? in
        guard let vector = prints[voice], (seconds[voice] ?? 0) >= VoiceLibrary.secondsToMatch else { return nil }
        return similarity(of: vector, to: me, library: library)
    }
    let alone = voices.count == 1

    var names: [String: VoiceName] = [:]
    var warnings: [String] = []
    let mine = voices.filter { (likeMe($0) ?? 0) >= VoiceLibrary.minimumSimilarity }
    if !mine.isEmpty {
        for voice in mine {
            let certain = voice == loudest && (isCall || alone)
            names[voice] = VoiceName(
                name: me, basis: certain ? .ownMicrophone : .voiceprint, votes: 0, observed: 0,
                similarity: certain ? nil : likeMe(voice))
        }
    } else if (!knowsMe || likeMe(loudest) == nil) && (isCall || alone) {
        names[loudest] = VoiceName(name: me, basis: .ownMicrophone, votes: 0, observed: 0)
    } else if !isCall, let likeness = likeMe(loudest), likeness < notTheRecorder {
        warnings.append(
            "On \(me)'s microphone the voice that speaks the most (\(loudest)) does not sound like theirs (\(decimal(likeness))): "
                + "it is another person in the room, and \(me) may have spoken too little to be told apart.")
    } else {
        names[loudest] = VoiceName(name: me, basis: .mostOnMicrophone, votes: 0, observed: 0)
        if !alone {
            warnings.append(
                "\(voices.count) voices speak on \(me)'s microphone and none sounds enough like theirs: "
                    + "\(me) is \(loudest), the voice that speaks the most. To be checked.")
        }
    }

    if isCall {
        for voice in voices where names[voice] == nil && (seconds[voice] ?? 0) < VoiceLibrary.secondsToMatch {
            names[voice] = VoiceName(name: me, basis: .ownMicrophone, votes: 0, observed: 0)
        }
    }

    // The others: someone the library knows from a microphone, or nobody
    let others = prints.filter { names[$0.key] == nil }
    let known = recognizeVoices(names: names, prints: others, seconds: seconds, kind: .microphone, library: library)
    for voice in voices.sorted() where known.names[voice] == nil && (seconds[voice] ?? 0) >= VoiceLibrary.secondsToMatch {
        let minutes = decimal((seconds[voice] ?? 0) / 60)
        warnings.append(isCall
            // " voice M1 (": what `namingVoice` looks for to drop this warning once the voice has a name
            ? "On \(me)'s microphone there is also the voice \(voice) (\(minutes) min), which is not \(me) and is not in the "
                + "voice library: someone near \(me), or background noise (broken phrases). Do not attribute its phrases to \(me)."
            : "\(voice) also speaks on \(me)'s microphone (\(minutes) min): another person in the room, whom the voice library "
                + "does not know from a microphone yet (people known only from Teams calls are not recognized here). "
                + "Work out who it is from the content; \(me) can say who with “Who's this?” and next time they will be recognized.")
    }
    return VoiceRecognition(names: known.names, warnings: warnings + known.warnings, doubtful: known.doubtful)
}

/// Below this a voice is clearly not the recorder's (different people measured up to 0.45 on 29/10, the recorder
/// with himself 0.70-0.94 across microphones).
public let notTheRecorder = 0.45

/// How much a voice sounds like a person, against their prints from a microphone and from mixed recordings (where
/// the recorder's own voice also came through a microphone); nil when the library does not know them.
public func similarity(of vector: [Float], to name: String, library: VoiceLibrary) -> Double? {
    [TrackKind.microphone, .mixed]
        .compactMap { kind in library.similarities(to: vector, kind: kind).first { $0.name == name }?.similarity }
        .max()
}

/// When the microphone gave one voice that does not sound like the recorder (whom the library knows), the diarizer
/// may have merged a short speaker into the other: the recorder, saying little in a meeting in person (30/10:
/// 0.6 min of Ferruccio inside 2.8 min of Piero, split right when told there were two). True if worth trying again.
public func shouldSplitMicrophone(prints: [String: [Float]], seconds: [String: Double], recorder: String, library: VoiceLibrary) -> Bool {
    guard prints.count == 1, let (voice, vector) = prints.first, (seconds[voice] ?? 0) >= 30,
          let likeness = similarity(of: vector, to: library.corrected(recorder), library: library)
    else { return false }
    return likeness < VoiceLibrary.minimumSimilarity
}

/// The split is better only if one of its voices sounds like the recorder.
public func splitFindsRecorder(prints: [String: [Float]], seconds: [String: Double], recorder: String, library: VoiceLibrary) -> Bool {
    prints.contains { voice, vector in
        (seconds[voice] ?? 0) >= VoiceLibrary.secondsToMatch
            && (similarity(of: vector, to: library.corrected(recorder), library: library) ?? 0) >= VoiceLibrary.minimumSimilarity
    }
}

/// Seconds of speech of each voice.
public func secondsByVoice(_ turns: [SpeakerTurn]) -> [String: Double] {
    Dictionary(grouping: turns, by: \.speaker).mapValues { $0.reduce(0) { $0 + $1.end - $1.start } }
}

/// The "Speaker Mapping" table of transcript.md: each voice label ("S1", "M2") with the name it was written as.
public func voiceTable(_ markdown: String) -> [String: String] {
    var table: [String: String] = [:]
    for line in markdown.split(separator: "\n") where line.hasPrefix("| ") {
        let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard cells.count >= 2, let label = cells[0].split(separator: " ").first, cells[0].contains("min)") else { continue }
        table[String(label)] = cells[1]
    }
    return table
}

/// Gives an anonymous voice of transcript.md its name, as if the engine had found it: its paragraphs, its row in
/// the Speaker Mapping, the moments marked during the call and the lists of who spoke and who has no name.
/// From there `voices --learn` learns the voice, and Claude reads the right name.
public func namingVoice(_ markdown: String, label: String, from anonymous: String, to name: String) -> String {
    var lines = markdown.components(separatedBy: "\n")
    for index in lines.indices {
        var line = lines[index]
        if line.hasPrefix("**\(anonymous)** [") {
            line = "**\(name)**" + line.dropFirst("**\(anonymous)**".count)
        } else if line.hasPrefix("| \(label) (") {
            var cells = line.components(separatedBy: " | ")
            if cells.count >= 3 {
                cells[1] = name
                cells[2] = "name given by hand |"
                line = cells.prefix(3).joined(separator: " | ")
            }
        } else if let label = TranscriptFormat.forms(TranscriptFormat.speakers).first(where: { line.hasPrefix($0) }) {
            let listed = line.components(separatedBy: ":** ").dropFirst().joined(separator: ":** ")
                .trimmingCharacters(in: .whitespaces).components(separatedBy: ", ").filter { !$0.isEmpty }
            let names = Set(listed + [name]).sorted()
            line = "\(label)\(names.count)):** \(names.joined(separator: ", "))  "
        } else if let label = TranscriptFormat.forms(TranscriptFormat.unnamed).first(where: { line.hasPrefix($0) }) {
            let rest = line.dropFirst(label.count)
            guard let end = rest.range(of: ". ") else { continue }
            let unnamed = rest[..<end.lowerBound].components(separatedBy: ", ").filter { $0 != anonymous }
            line = unnamed.isEmpty ? "" : "\(label)\(unnamed.joined(separator: ", "))" + rest[end.lowerBound...]
        } else if line.hasPrefix("> ⚠️ "), line.contains(" voice \(label) (") || line.contains(" la voce \(label) (") {
            // "not the recorder, someone nearby or noise": now it has a name
            line = ""
        } else if line.hasPrefix("- **[") {
            line = line.replacingOccurrences(of: "**\(anonymous)**:", with: "**\(name)**:")
        }
        lines[index] = line
    }
    return lines.joined(separator: "\n")
}
