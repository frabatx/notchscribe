import Foundation

/// Everything the engine learned about one recording.
public struct EngineResult: Codable, Sendable {
    public var title: String
    public var date: String?
    public var duration: Double
    /// Seconds to add to every time when the recording was trimmed with --start.
    public var offset: Double
    public var words: [Word]
    public var turns: [SpeakerTurn]
    public var utterances: [Utterance]
    public var voiceNames: [String: VoiceName]
    public var speaking: [SpeakingSample]
    public var participants: [String]
    /// The person who made the recording (--me)
    public var recorder: String?
    public var frames: [Frame]
    /// Moments flagged with ⭐ during the recording
    public var markers: [MarkerEntry]
    /// Problems with the recording worth knowing when reading the transcript (e.g. the microphone track is missing)
    public var warnings: [String]?
    public var timings: [String: Double]

    public init(
        title: String, date: String?, duration: Double, offset: Double, words: [Word], turns: [SpeakerTurn],
        utterances: [Utterance], voiceNames: [String: VoiceName], speaking: [SpeakingSample],
        participants: [String], recorder: String?, frames: [Frame], markers: [MarkerEntry] = [],
        warnings: [String] = [], timings: [String: Double]
    ) {
        self.title = title
        self.date = date
        self.duration = duration
        self.offset = offset
        self.words = words
        self.turns = turns
        self.utterances = utterances
        self.voiceNames = voiceNames
        self.speaking = speaking
        self.participants = participants
        self.recorder = recorder
        self.frames = frames
        self.markers = markers
        self.warnings = warnings.isEmpty ? nil : warnings
        self.timings = timings
    }

    /// Anonymous voices become "Voice 1, 2…" in order of first appearance; named ones use the Teams name.
    public var displayNames: [String: String] {
        var names: [String: String] = [:]
        var counter = 0
        for utterance in utterances where names[utterance.speaker] == nil {
            if let named = voiceNames[utterance.speaker] {
                names[utterance.speaker] = named.name
            } else {
                counter += 1
                names[utterance.speaker] = TranscriptFormat.voiceLabel(counter)
            }
        }
        return names
    }
}

/// Writes transcript.md: a header (date, duration, who spoke), how each voice got its name, the moments marked, the
/// screenshots and what was said. The labels are `TranscriptFormat`'s.
public enum MarkdownWriter {
    public static func render(_ result: EngineResult, generatedBy: String = "notchscribe-engine (Parakeet v3 + FluidAudio + Apple OCR, all on this Mac)") -> String {
        let names = result.displayNames
        let ts = { (t: Double) in formatTimestamp(t + result.offset) }
        var lines: [String] = ["# \(result.title)", ""]

        if let date = result.date { lines.append("\(TranscriptFormat.date) \(date)  ") }
        let total = Int(result.duration)
        let duration = total >= 3600
            ? "\(total / 3600)h \(String(format: "%02d", total % 3600 / 60))m \(total % 60)s"
            : "\(total / 60)m \(total % 60)s"
        lines.append("\(TranscriptFormat.duration) \(duration)  ")
        let speakers = Set(result.voiceNames.values.map(\.name))
        if !speakers.isEmpty {
            lines.append("\(TranscriptFormat.speakers)\(speakers.count)):** \(speakers.sorted().joined(separator: ", "))  ")
        }
        let others = Set(result.participants).subtracting(speakers).sorted()
        if !others.isEmpty {
            lines.append("\(TranscriptFormat.otherNames) (also from the chat list, not necessarily in the meeting): \(others.joined(separator: ", "))  ")
        }
        let people = speakers.union(result.participants).sorted()
        lines.append("\(TranscriptFormat.generatedBy) \(generatedBy)  ")
        lines.append("")
        for warning in result.warnings ?? [] {
            lines.append("> ⚠️ \(warning)")
            lines.append("")
        }

        lines.append(TranscriptFormat.speakerMapping)
        lines.append("")
        lines.append(TranscriptFormat.mappingHeader)
        lines.append("|---|---|---|")
        let speakingTime = Dictionary(grouping: result.turns, by: \.speaker)
            .mapValues { $0.reduce(0) { $0 + $1.end - $1.start } }
        for voice in speakingTime.keys.sorted(by: { speakingTime[$0]! > speakingTime[$1]! }) {
            let minutes = String(format: "%.1f min", speakingTime[voice]! / 60)
            if let named = result.voiceNames[voice] {
                let how: String
                switch named.basis {
                case .teamsBorder: how = "marked on screen as \"speaking\" (Teams or Meet) \(named.votes) times out of \(named.observed)"
                case .recorder: how = "no named tile lit \(named.votes) times out of \(named.observed): the recorder"
                case .onlyParticipant: how = "the only other person left on screen in the call"
                case .systemAudio: how = "system audio, may include multiple speakers"
                case .ownMicrophone: how = "the recorder's microphone track: certain"
                case .voiceprint: how = "recognised by voice (similarity \(decimal(named.similarity ?? 0)) with the library)"
                case .checkedByHand: how = "name checked by hand"
                case .mostOnMicrophone: how = "the voice that speaks most in the recorder's microphone: likely, to be checked"
                }
                lines.append("| \(voice) (\(minutes)) | \(named.name) | \(how) |")
            } else {
                let how = isMicrophoneVoice(voice)
                    ? "in the recorder's microphone but not the recorder: someone nearby, or background noise" : "not recognised"
                lines.append("| \(voice) (\(minutes)) | \(names[voice] ?? voice) | \(how) |")
            }
        }
        lines.append("")
        let unnamed = speakingTime.keys.filter { result.voiceNames[$0] == nil }.compactMap { names[$0] }.sorted()
        if !unnamed.isEmpty && !people.isEmpty {
            let recorder = result.recorder.map { " (\($0))" } ?? ""
            lines.append("\(TranscriptFormat.unnamed)\(unnamed.joined(separator: ", ")). People seen on screen: "
                + "\(people.joined(separator: ", ")). The recorder\(recorder) has no named tile: "
                + "who is who must be worked out from the content (who is called by name, who presents what).")
            lines.append("")
        }

        if !result.markers.isEmpty {
            lines.append(TranscriptFormat.markers)
            lines.append("")
            lines.append("Marked during the call by the recorder, sometimes with a note: look at them carefully, "
                + "reading the transcript a couple of minutes before and after.")
            lines.append("")
            for marker in result.markers {
                // What was being said in the 30 seconds before the star and the 15 after
                let context = result.utterances
                    .filter { $0.end >= marker.time - 30 && $0.start <= marker.time + 15 }
                    .map { "**\(names[$0.speaker] ?? $0.speaker)**: \($0.text)" }
                    .joined(separator: " ")
                let note = marker.note.flatMap { $0.isEmpty ? nil : " Recorder's note: «\($0)»." } ?? ""
                lines.append("- **[\(ts(marker.time))]**\(note) " + (context.isEmpty ? "—" : String(context.suffix(500))))
            }
            lines.append("")
        }

        if !result.frames.isEmpty {
            lines.append(TranscriptFormat.frames)
            lines.append("")
            for frame in result.frames {
                let text = frame.headlines.joined(separator: " · ")
                lines.append("- **[\(ts(frame.time))]** `\(frame.file)`" + (text.isEmpty ? "" : " — \(text)"))
            }
            lines.append("")
        }

        lines.append(TranscriptFormat.transcript)
        lines.append("")
        for paragraph in consolidate(result.utterances) {
            lines.append("**\(names[paragraph.speaker] ?? paragraph.speaker)** [\(ts(paragraph.start)) → \(ts(paragraph.end))]")
            lines.append(": \(paragraph.text)")
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
}
