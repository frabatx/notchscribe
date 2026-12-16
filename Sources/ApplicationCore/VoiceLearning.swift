import EngineCore
import Foundation

package enum VoiceRequest {
    case list
    case collect(URL)
    case learn(media: URL, transcript: URL)
    case name(package: URL, label: String, name: String)
    case rename(String, to: String)
    case forget(String)
}

extension TranscriptionPipeline {
    func handle(_ request: VoiceRequest) async throws {
        switch request {
        case .collect(let folder):
            try await collectUnknownVoices(in: folder)
        case .learn(let media, let transcript):
            try await importVoices(media: media, transcript: transcript)
        case .name(let folder, let label, let name):
            try await nameVoice(package: folder, label: label, name: name)
        case .rename(let name, let newName):
            guard try storage.updateLibrary({ $0.rename(name, to: newName) }) else {
                throw CommandFailure("\(name) is not in the voice library, or the new name is empty")
            }
            report("\(name) is now \(newName)")
        case .forget(let name):
            guard try storage.updateLibrary({ $0.forget(name) }) else {
                throw CommandFailure("\(name) is not in the voice library")
            }
            report("Forgot \(name)'s voice")
        case .list:
            listVoices()
        }
    }

    private func listVoices() {
        let library = storage.library()
        report("Voice library: \(storage.libraryURL.path)")
        if library.voices.isEmpty { report("  (empty)") }
        for voice in library.voices {
            let minutes = voice.prints.reduce(0) { $0 + $1.seconds } / 60
            let kinds = Set(voice.prints.map(\.kind.rawValue)).sorted().joined(separator: ", ")
            let last = voice.prints.map(\.date).max() ?? "?"
            let count = voice.prints.count == 1 ? "1 voiceprint" : "\(voice.prints.count) voiceprints"
            report(String(format: "  %@ — %@ (%@), %.0f min of speech, last %@", voice.name, count, kinds, minutes, last))
        }
        for (wrong, right) in library.corrections.sorted(by: { $0.key < $1.key }) { report("  name corrected: \(wrong) → \(right)") }
    }

    /// `voices --name FOLDER --voice M1 --as NAME`: gives an anonymous voice of a recording its name in transcript.md,
    /// as "Who's this?" does in the panel, then learns the recording's voices.
    func nameVoice(package folder: URL, label: String, name: String) async throws {
        let transcript = folder.appendingPathComponent("transcript.md")
        let markdown = try String(contentsOf: transcript, encoding: .utf8)
        guard let shown = voiceTable(markdown)[label] else {
            throw CommandFailure("Voice \(label) is not in the Speaker Mapping of \(transcript.path)")
        }
        guard !name.isEmpty else {
            throw CommandFailure("The name is missing: --as \"First Last\"")
        }
        try namingVoice(markdown, label: label, from: shown, to: name).write(to: transcript, atomically: true, encoding: .utf8)
        report("\(label) (\(shown)) is now \(name) in \(transcript.path)")
        try storage.updateUnknown { $0.remove(["\(folder.path)|\(label)"]) }
        try await importVoices(media: folder, transcript: transcript)
    }

    /// The voices of one track that stayed without a name and talked enough for a print, for `UnknownVoices`.
    func unknownVoices(
        _ diarization: Diarization, named: Set<String>, only talking: Set<String>? = nil, kind: TrackKind, recording: URL,
        date: String
    ) -> [UnknownVoice] {
        let seconds = secondsByVoice(diarization.turns)
        return diarization.prints.compactMap { voice, vector in
            guard !named.contains(voice), talking?.contains(voice) ?? true,
                  let talk = seconds[voice], talk >= VoiceLibrary.secondsToMatch else { return nil }
            return UnknownVoice(recording: recording.path, label: voice, kind: kind, seconds: talk, date: date, vector: vector)
        }
        .sorted { $0.label < $1.label }
    }

    /// `voices --collect`: the prints of the voices still without a name in the recordings already transcribed, for the
    /// app to group them. Only recordings made with the voice library on; each track with such voices is separated
    /// again (as many voices as the transcript has on it) and the new voices are matched to the old labels by time.
    func collectUnknownVoices(in folder: URL) async throws {
        let packages = (try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
            .filter { MeetingPackage.isPackage($0) }.sorted { $0.path < $1.path }
        let store = storage.unknown()
        var found = 0
        for url in packages {
            let package = MeetingPackage(folder: url)
            guard let info = try? package.readInfo(), info.voiceLibrary == true,
                  let markdown = try? String(contentsOf: url.appendingPathComponent("transcript.md"), encoding: .utf8),
                  let result = try? JSONDecoder().decode(EngineResult.self, from: Data(contentsOf: url.appendingPathComponent("engine.json")))
            else { continue }
            let anonymous = Set(voiceTable(markdown).filter { $0.value.hasPrefix("Voice ") || $0.value.hasPrefix("Voce ") }.keys)
            let already = store.labels(of: url.path)
            guard !anonymous.isEmpty, !anonymous.isSubset(of: already) else {
                if anonymous.isEmpty && !already.isEmpty {
                    try storage.updateUnknown { $0.replace(recording: url.path, with: []) }
                }
                continue
            }
            report("\(url.lastPathComponent): \(anonymous.sorted().joined(separator: ", "))")
            var voices: [UnknownVoice] = []
            for (track, kind, onTrack) in [
                (package.callURL, TrackKind.call, { (label: String) in !isMicrophoneVoice(label) }),
                (package.micURL, TrackKind.microphone, isMicrophoneVoice),
            ] {
                let old = result.turns.filter { onTrack($0.speaker) }
                guard old.contains(where: { anonymous.contains($0.speaker) }), FileManager.default.fileExists(atPath: track.path)
                else { continue }
                let wav = temporaryWAV()
                defer { try? FileManager.default.removeItem(at: wav) }
                guard await readTrack(track, to: wav, label: "  \(kind == .call ? "call" : "microphone") audio") != nil else { continue }
                let count = Set(old.map(\.speaker)).count
                let again = try await step("  voices separated again (FluidAudio)") {
                    try await speech.diarize(wav: wav, speakers: count >= 2 ? count : nil)
                }
                let labels = matchVoices(again.turns, to: old)
                let seconds = secondsByVoice(old)
                for (voice, vector) in again.prints {
                    guard let label = labels[voice], anonymous.contains(label), let talk = seconds[label],
                          talk >= VoiceLibrary.secondsToMatch else { continue }
                    voices.append(UnknownVoice(
                        recording: url.path, label: label, kind: kind, seconds: talk, date: result.date ?? "", vector: vector))
                }
            }
            // The user may have named a voice while diarization was running.
            guard (try? String(contentsOf: url.appendingPathComponent("transcript.md"), encoding: .utf8)) == markdown else { continue }
            try storage.updateUnknown { $0.replace(recording: url.path, with: voices.sorted { $0.label < $1.label }) }
            found += voices.count
            report("  kept \(voices.count) voiceprints")
        }
        report("Unnamed voices to group: \(storage.unknown().proposable.count) (\(found) new)")
    }

    /// Learns the voices of a past recording whose transcript names were checked by hand. The library still has its
    /// say: a voice that sounds much more like another known person is reported and not learned.
    /// A package has two tracks: the names written for the call's voices are looked for on call.m4a, those for the
    /// microphone's (in person, the people in the room) on mic.m4a.
    func importVoices(media: URL, transcript: URL) async throws {
        let markdown = try String(contentsOf: transcript, encoding: .utf8)
        let source = recordingSource(media)
        let date = source.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression).map { String(source[$0]) } ?? ""
        var tracks: [LearnTrack] = []
        let paragraphs = namedStretches(fromTranscript: markdown)
        if MeetingPackage.isPackage(media) {
            let package = MeetingPackage(folder: media)
            // The names as the Speaker Mapping says now, on the engine's exact turns, and the paragraphs' names
            let table = voiceTable(markdown)
            let turns = (try? JSONDecoder().decode(EngineResult.self, from: Data(contentsOf: package.folder.appendingPathComponent("engine.json"))))?.turns ?? []
            let onMicrophone = Set(table.filter { isMicrophoneVoice($0.key) }.values)
            let onCall = Set(table.filter { !isMicrophoneVoice($0.key) }.values)
            tracks.append(try await importTrack(
                package.callURL, kind: .call, label: "call",
                stretches: namedStretches(turns: turns.filter { !isMicrophoneVoice($0.speaker) }, table: table)
                    + paragraphs.filter { table.isEmpty || onCall.contains($0.name) },
                source: source, date: date))
            // As many voices as people named on the microphone: left to itself the diarizer may merge one who said
            // little into another, and that print would sound like both (30/10: Ferruccio inside Piero)
            tracks.append(try await importTrack(
                package.micURL, kind: .microphone, label: "microphone",
                stretches: namedStretches(turns: turns.filter { isMicrophoneVoice($0.speaker) }, table: table)
                    + paragraphs.filter { onMicrophone.contains($0.name) },
                speakers: onMicrophone.count >= 2 ? onMicrophone.count : nil, source: source, date: date))
        } else {
            tracks.append(try await importTrack(
                media, kind: .mixed, label: "recording", stretches: paragraphs, source: source, date: date))
        }
        let learned = try storage.updateLibrary { library in
            tracks.flatMap { $0(&library) }
        }
        guard !learned.isEmpty else {
            report("No voice learned")
            return
        }
        report("Voice library: learned \(learned.joined(separator: ", "))")
    }

    /// Run audio extraction and diarization before locking the library, then apply both tracks together.
    typealias LearnTrack = (inout VoiceLibrary) -> [String]

    /// One track of `importVoices`: its voices take the names of the stretches they were heard in.
    func importTrack(
        _ audio: URL, kind: TrackKind, label: String, stretches: [NamedStretch], speakers: Int? = nil,
        source: String, date: String
    ) async throws -> LearnTrack {
        guard !stretches.isEmpty, FileManager.default.fileExists(atPath: audio.path) else { return { _ in [] } }
        let wav = temporaryWAV()
        defer { try? FileManager.default.removeItem(at: wav) }
        _ = try await step("\(label.prefix(1).uppercased() + label.dropFirst()) audio extracted") { try await inputs.extract(from: audio, to: wav, start: nil, stop: nil) }
        let diarization = try await step("\(label.prefix(1).uppercased() + label.dropFirst()) voices separated (FluidAudio)") { try await speech.diarize(wav: wav, speakers: speakers) }
        let seconds = secondsByVoice(diarization.turns)
        let names = namesFromStretches(stretches, turns: diarization.turns)
        return { [self] library in
            let recognition = recognizeVoices(names: names, prints: diarization.prints, seconds: seconds, kind: kind, library: library)
            for warning in recognition.warnings { report("⚠︎ \(warning)") }
            for (voice, named) in names.sorted(by: { $0.key < $1.key }) {
                report(String(format: "  %@ %@ → %@ (%.0f min)", label, voice, named.name, (seconds[voice] ?? 0) / 60))
            }
            return library.learn(from: recognition, prints: diarization.prints, seconds: seconds, kind: kind, source: source, date: date)
        }
    }

    /// The name a recording goes by in the voice library, one print per person per recording: its own name when it
    /// has a date ("2026-10-22 12-40-52.mov"), else its folder's ("2026-10-26 10-39-47/audio.wav").
    func recordingSource(_ media: URL) -> String {
        let stem = MeetingPackage.isPackage(media) ? media.lastPathComponent : media.deletingPathExtension().lastPathComponent
        let folder = media.deletingLastPathComponent().lastPathComponent
        let hasDate = { (name: String) in name.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression) != nil }
        return hasDate(stem) || !hasDate(folder) ? stem : folder
    }
}
