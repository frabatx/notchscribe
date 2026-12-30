import Foundation
import EngineCore
import ApplicationCore

// The caller passes only a session name. Keep the model-specific library in
// local app data, separate from recordings and from the Mac embeddings.
struct WindowsReview: Decodable {
    let action: String
    let session: String
    let id, name: String?
    let all: Bool?
    let turns: [Turn]?
    let words: [TimedWord]?
    let mixedPrecision: Bool?
    let screen: ScreenScan?

    struct ScreenScan: Decodable {
        let samples: [SpeakingSample]
        let unavailable: Bool
    }

    private struct AudioGap: Decodable {
        let start, end: Double
        let microphone, call: Bool
    }

    struct TimedWord: Decodable {
        let start, end: Double
        let text: String
        let mic: Bool
    }
    let duration: Double?
    let text, provider, executable, language, configFolder: String?

    struct Turn: Decodable {
        let start, duration: Double
        let mic: Bool
        let text: String
        let vector: Data?
    }

    private enum Failure: Error { case invalid }
    private static let files = FileManager.default

    static func response(_ input: Data) async throws -> Data {
        let env = ProcessInfo.processInfo.environment
        guard let root = env["NOTCHSCRIBE_DESKTOP_RECORDINGS"], !root.isEmpty,
              let store = env["NOTCHSCRIBE_VOICES"], !store.isEmpty else { throw Failure.invalid }
        let request = try JSONDecoder().decode(Self.self, from: input)
        let base = URL(fileURLWithPath: root, isDirectory: true)
        let folders = files.fileExists(atPath: root)
            ? try files.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isSymbolicLinkKey], options: .skipsHiddenFiles) : []
        let protected = ["meeting.json", "engine.json", "mic.wav", "call.wav", "frames", "frames.jsonl", "transcript.md",
                         "punti.md", "markers.jsonl", "interruptions.jsonl", "nota-bozza.md", "nota-bozza.json", "note.md", "desktop-note.json", "nota-esito.json"]
        let allowed = folders.filter { folder in
            folder.lastPathComponent.range(of: #"^\d{4}-\d\d-\d\d \d\d-\d\d-\d\d(-[a-f0-9]{32})?$"#, options: .regularExpression) != nil
                && (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true
                && MeetingPackage.isPackage(folder)
                && !protected.contains { file in
                    (try? files.destinationOfSymbolicLink(atPath: folder.appendingPathComponent(file).path)) != nil
                }
        }
        let here = allowed.first { $0.lastPathComponent == request.session }
        if request.action == "transcribe" {
            guard let here else { throw Failure.invalid }
            return try request.transcribe(MeetingPackage(folder: here))
        }
        if request.action.hasPrefix("people") {
            return try request.people(here, allowed: Set(allowed.map(\.path)))
        }
        guard let data = env["NOTCHSCRIBE_DESKTOP_DATA"], !data.isEmpty,
              ["draft", "load", "routes", "plan", "approve", "tasks", "suggest", "quickTask", "checkTasks"].contains(request.action)
        else { throw Failure.invalid }
        let notes = WindowsNotes(data: URL(fileURLWithPath: data, isDirectory: true), provider: request.provider,
                                 executable: request.executable, language: request.language, configFolder: request.configFolder)
        let event = await notes.handle(request.action, folder: here, folders: allowed, text: request.text ?? "")
        return try JSONEncoder().encode(event)
    }

    private func transcribe(_ package: MeetingPackage) throws -> Data {
        let info = try package.readInfo()
        let folder = package.folder
        let transcript = folder.appendingPathComponent("transcript.md")
        guard var turns, let duration, duration >= 0, duration < 86400,
              !Self.files.fileExists(atPath: transcript.path) else { throw Failure.invalid }
        if words == nil && !info.headphones { turns = Self.withoutEcho(turns) }
        let date = String(session.prefix(10))
        var labels = turns.map { $0.mic ? "M1" : "output" }
        var segments: [UnknownVoice] = []
        for (index, turn) in turns.enumerated() {
            guard turn.start >= 0, turn.start < 86400, turn.duration > 0, turn.duration <= 30 else { throw Failure.invalid }
            guard info.voiceLibrary == true, !turn.mic, let data = turn.vector else { continue }
            guard data.count == 256 * MemoryLayout<Float>.size else { throw Failure.invalid }
            var vector = Array(repeating: Float(0), count: 256)
            _ = vector.withUnsafeMutableBytes { data.copyBytes(to: $0) }
            guard vector.allSatisfy(\.isFinite) else { throw Failure.invalid }
            segments.append(UnknownVoice(recording: folder.path, label: String(index), kind: .call,
                seconds: turn.duration, date: date, vector: vector))
        }
        var prints: [String: [Float]] = [:], seconds: [String: Double] = [:]
        for (index, group) in groupVoices(segments).enumerated() {
            let label = "S\(index + 1)"
            var sum = Array(repeating: Float(0), count: 256)
            for segment in group {
                labels[Int(segment.label)!] = label
                sum = zip(sum, segment.vector).map(+)
                seconds[label, default: 0] += segment.seconds
            }
            prints[label] = sum
        }
        let frames = MeetingPackage.readLines(FrameEntry.self, from: package.framesURL)
        let frameTimes = Set(frames.map(\.time))
        var observed = Set<Double>()
        let samples = info.voiceLibrary == true ? (screen?.samples ?? []).filter {
            $0.time >= 0 && $0.time <= duration && frameTimes.contains($0.time) &&
            observed.insert($0.time).inserted && ($0.name.map(looksLikeTileLabel) ?? true)
        } : []
        let spans = zip(turns, labels).map { turn, label in
            SpeakerTurn(speaker: label, start: turn.start, end: turn.start + turn.duration)
        }
        // Never give the entire unclustered "Call" track one person's name.
        // Require independent votes, and leave ties and overlapping speakers anonymous.
        let remote = spans.filter { $0.speaker != "M1" }
        let remoteVoices = remote.filter { prints[$0.speaker] != nil }
        let votes = samples.filter { sample in
            remote.lazy.filter { $0.start <= sample.time && sample.time <= $0.end }.prefix(2).count == 1
        }
        var names = nameVoices(turns: remoteVoices, samples: votes, recorderOnOwnTrack: true, minShare: 0.6)
        if labels.contains("M1") { names["M1"] = VoiceName(name: "You", basis: .ownMicrophone, votes: 0, observed: 0) }
        if labels.contains("output") { names["output"] = VoiceName(name: "Call", basis: .systemAudio, votes: 0, observed: 0) }
        if info.voiceLibrary == true {
            let library = try Self.load(VoiceLibrary.defaultURL, or: VoiceLibrary())
            names = recognizeVoices(names: names, prints: prints, seconds: seconds, kind: .call, library: library).names
            var unknown = try Self.load(UnknownVoices.defaultURL, or: UnknownVoices())
            let found = prints.compactMap { label, vector -> UnknownVoice? in
                guard names[label] == nil, let time = seconds[label], time >= VoiceLibrary.secondsToMatch else { return nil }
                return UnknownVoice(recording: folder.path, label: label, kind: .call, seconds: time, date: date, vector: vector)
            }
            unknown.replace(recording: folder.path, with: found)
            try unknown.save()
        }
        let speech: [Utterance]
        var timed: [Word] = []
        if let words {
            guard words.allSatisfy({ $0.start >= 0 && $0.end >= $0.start && $0.end < 86401 }) else { throw Failure.invalid }
            let ordered = words.sorted { $0.start < $1.start }
            let call = ordered.filter { !$0.mic }.map { Word(text: $0.text, start: $0.start, end: $0.end) }
            let mic = ordered.filter(\.mic).map { Word(text: $0.text, start: $0.start, end: $0.end) }
            let cleaned = info.headphones ? mic : removeEcho(micWords: mic, callWords: call, window: 0.45, minimumRun: 3)
            let own = cleaned.map { (word: $0, speaker: "M1") }
            // Allow the 200 ms pre-roll plus half an encoder frame of timestamp rounding.
            let others = assignSpeakers(words: call, turns: remote, policy: .supported(maxGap: 0.24, fallback: "output"))
            let labeled = (others + own).sorted { $0.word.start < $1.word.start }
            if !own.isEmpty { names["M1"] = VoiceName(name: "You", basis: .ownMicrophone, votes: 0, observed: 0) }
            else { names.removeValue(forKey: "M1") }
            if others.contains(where: { $0.speaker == "output" }) {
                names["output"] = VoiceName(name: "Call", basis: .systemAudio, votes: 0, observed: 0)
            }
            timed = labeled.map(\.word)
            speech = groupUtterances(labeled)
        } else {
            speech = zip(turns, labels).map { turn, label in
                Utterance(speaker: label, start: turn.start, end: turn.start + turn.duration, text: turn.text)
            }
        }
        let gaps = MeetingPackage.readLines(AudioGap.self, from: folder.appendingPathComponent("interruptions.jsonl"))
        var warnings = gaps.compactMap { gap -> String? in
            guard gap.start >= 0, gap.end >= gap.start, gap.end <= duration + 1 else { return nil }
            let source = gap.microphone && gap.call ? "Both audio tracks" : gap.microphone ? "Microphone" : "Call audio"
            return "\(source) interrupted from \(Int(gap.start))s to \(Int(gap.end))s."
        }
        if info.voiceLibrary == true && screen?.unavailable == true {
            warnings.append("Could not read all speaker labels. Check the local OCR files.")
        }
        let result = EngineResult(title: info.title, date: date, duration: duration, offset: 0, words: timed,
            turns: spans,
            utterances: speech, voiceNames: names, speaking: samples, participants: [], recorder: "You",
            frames: frames.map { Frame(time: $0.time, file: $0.file, lines: []) },
            markers: MeetingPackage.readLines(MarkerEntry.self, from: package.markersURL), warnings: warnings, timings: [:])
        try JSONEncoder().encode(result).write(to: folder.appendingPathComponent("engine.json"), options: .atomic)
        let parakeet = mixedPrecision == true ? "Parakeet v3 (INT8 encoder, FP32 decoder and joiner)" : "Parakeet v3 INT8"
        let model = words == nil ? "Whisper Tiny" : parakeet
        let markdown = MarkdownWriter.render(result, generatedBy: "notchscribe Desktop (\(model), locally on Windows)")
        try Data(markdown.utf8).write(to: transcript, options: .withoutOverwriting)
        return try JSONEncoder().encode(["state": speech.isEmpty ? "empty" : "ready"])
    }

    // Whisper Tiny supplies whole turns, not word times. Only drop an exact
    // concurrent phrase, preserving partial matches and the original WAVs.
    private static func withoutEcho(_ turns: [Turn]) -> [Turn] {
        func phrase(_ text: String) -> String? {
            let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }
            return words.count >= 3 ? words.joined(separator: " ") : nil
        }
        var remote: [String: [Double]] = [:]
        for turn in turns where !turn.mic {
            if let key = phrase(turn.text) { remote[key, default: []].append(turn.start) }
        }
        return turns.filter { turn in
            guard turn.mic, let key = phrase(turn.text), let starts = remote[key] else { return true }
            return !starts.contains { (0.04...0.45).contains(turn.start - $0) }
        }
    }

    private static func load<T: Decodable>(_ url: URL, or empty: T) throws -> T {
        guard files.fileExists(atPath: url.path) else { return empty }
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }

    private func people(_ here: URL?, allowed: Set<String>) throws -> Data {
        var known = try Self.load(VoiceLibrary.defaultURL, or: VoiceLibrary())
        var unknown = try Self.load(UnknownVoices.defaultURL, or: UnknownVoices())
        func groups() -> [VoiceGroup] {
            VoiceGroup.load(including: here, tidy: false, allowedFolders: allowed).groups
        }
        if action != "peopleList" {
            guard let id else { throw Failure.invalid }
            switch action {
            case "peopleForget":
                guard known.forget(id) else { throw Failure.invalid }
                try known.save()
            case "peopleRename":
                guard known.rename(id, to: try checkedName()) else { throw Failure.invalid }
                try known.save()
            case "peopleName", "peopleIgnore", "peoplePlay":
                guard let group = groups().first(where: { $0.id == id }) else { throw Failure.invalid }
                if action == "peoplePlay" {
                    guard let voice = group.voices.first(where: { !$0.clips.isEmpty }), let clip = voice.clips.first else {
                        throw Failure.invalid
                    }
                    return try JSONEncoder().encode(Clip(session: voice.folder.lastPathComponent, start: clip.start, length: clip.duration))
                }
                if action == "peopleIgnore" {
                    unknown.ignore(Set(group.voices.map(\.key)))
                } else {
                    let person = try checkedName()
                    let selected = group.voices.filter { all == true || $0.folder.path == here?.path }
                    guard !selected.isEmpty else { throw Failure.invalid }
                    for voice in selected {
                        if try VoiceReview.name(voice, as: person),
                           let print = unknown.voices.first(where: { $0.key == voice.key }),
                           print.seconds >= VoiceLibrary.secondsToLearn {
                            known.learn(person, Voiceprint(vector: print.vector, kind: .call, seconds: print.seconds,
                                date: print.date, source: voice.folder.lastPathComponent))
                        }
                        unknown.remove([voice.key])
                    }
                    try known.save()
                }
                try unknown.save()
            default: throw Failure.invalid
            }
        }
        let people = known.voices.map { person in
            Person(name: person.name, calls: Set(person.prints.map(\.source)).count,
                minutes: person.prints.reduce(0) { $0 + $1.seconds } / 60,
                aliases: known.corrections.filter { $0.value == person.name }.keys.sorted())
        }
        let rows = groups().compactMap { group -> Row? in
            let local = group.voices.first { $0.folder.path == here?.path }
            guard let example = local ?? group.voices.first else { return nil }
            let keys = Set(group.voices.map(\.key))
            return Row(id: group.id, label: example.shownAs + " · Call · " + VoiceGroup.when(example.folder),
                sample: example.sample, resembles: group.resembles, calls: group.recordings.count, minutes: group.minutes,
                here: local != nil, canPlay: group.voices.contains { !$0.clips.isEmpty },
                learns: unknown.voices.contains { keys.contains($0.key) && $0.seconds >= VoiceLibrary.secondsToLearn })
        }
        return try JSONEncoder().encode(Snapshot(people: people, groups: rows, message: ""))
    }

    private func checkedName() throws -> String {
        let value = try VoiceReview.checkedName(name ?? "")
        guard !["you", "call", "tu"].contains(value.lowercased()) else { throw Failure.invalid }
        return value
    }
    private struct Clip: Encodable { let session: String; let start, length: Double }
    private struct Person: Encodable { let name: String; let calls: Int; let minutes: Double; let aliases: [String] }
    private struct Row: Encodable {
        let id, label, sample: String
        let resembles: String?
        let calls: Int
        let minutes: Double
        let here, canPlay, learns: Bool
    }
    private struct Snapshot: Encodable { let people: [Person]; let groups: [Row]; let message: String }
}
