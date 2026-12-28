import EngineCore
import Foundation

/// One analysis at a time. The caller supplies file decoders, speech models,
/// voice storage and presentation of progress, including the memory measurement.
@MainActor
package final class TranscriptionPipeline {
    let inputs: any MediaProcessing
    let speech: any Transcriber & Diarizer
    let storage: any VoiceStorage
    private let output: (String) -> Void
    private let peakMemoryMB: () -> Int
    private var busy = false
    private var timings: [String: Double] = [:]

    package init(
        inputs: any MediaProcessing, speech: any Transcriber & Diarizer, storage: any VoiceStorage,
        peakMemoryMB: @escaping () -> Int, output: @escaping (String) -> Void
    ) {
        self.inputs = inputs
        self.speech = speech
        self.storage = storage
        self.peakMemoryMB = peakMemoryMB
        self.output = output
    }

    private func begin() throws {
        guard !busy else { throw CommandFailure("An analysis is already running") }
        busy = true
        timings.removeAll()
    }

    package func processVoices(_ request: VoiceRequest) async throws {
        try begin()
        defer { busy = false }
        try await handle(request)
    }

    package func transcribe(_ request: TranscriptionRequest) async throws {
        try begin()
        defer { busy = false }
        if MeetingPackage.isPackage(request.media) {
            try await runPackage(request)
        } else {
            try await runRecording(request)
        }
    }

    func report(_ message: String) { output(message + "\n") }

    func step<T>(_ label: String, _ work: () async throws -> T) async rethrows -> T {
        let started = Date()
        output("… \(label)")
        let value = try await work()
        let elapsed = Date().timeIntervalSince(started)
        timings[label] = elapsed
        report(String(format: "\r✓ %@ (%.1f s, peak memory %d MB)", label, elapsed, peakMemoryMB()))
        return value
    }

    /// Separates the voices only when there is speech, and never lets a failure there stop the transcript:
    /// a silent call track (nobody else spoke) makes the diarizer throw "No speech detected".
    func diarizeIfSpoken(wav: URL, words: [Word], speakers: Int?, label: String) async -> Diarization {
        guard !words.isEmpty else {
            report("– \(label): nobody spoke on this track")
            return Diarization()
        }
        do {
            return try await step(label) { try await speech.diarize(wav: wav, speakers: speakers) }
        } catch {
            report("\n⚠︎ \(label) failed (\(error.localizedDescription)): the voices stay together")
            return Diarization()
        }
    }

    /// With the voice library on: names the voices the screen left anonymous, flags the names the voice contradicts,
    /// and learns the voices named for sure. The library is read and saved around this one recording.
    func useVoiceLibrary(names: [String: VoiceName], diarization: Diarization, kind: TrackKind, source: String, date: String?)
        -> VoiceRecognition
    {
        let library = storage.library()
        let seconds = secondsByVoice(diarization.turns)
        let recognition = recognizeVoices(
            names: names, prints: diarization.prints, seconds: seconds, kind: kind, library: library)
        learnVoices(recognition, prints: diarization.prints, seconds: seconds, kind: kind, source: source, date: date ?? "")
        return recognition
    }

    /// Teaches the library the voices named for sure on one track, and saves it.
    func learnVoices(
        _ recognition: VoiceRecognition, prints: [String: [Float]], seconds: [String: Double], kind: TrackKind,
        source: String, date: String
    ) {
        do {
            let learned = try storage.updateLibrary {
                $0.learn(from: recognition, prints: prints, seconds: seconds, kind: kind, source: source, date: date)
            }
            guard !learned.isEmpty else { return }
            report("  voice library: learned \(learned.joined(separator: ", "))")
        } catch {
            report("⚠︎ voice library not saved: \(error.localizedDescription)")
        }
    }

    /// For checking by eye: how much each voice on the microphone sounds like the people in the library, against
    /// their microphone prints and against those from calls and recordings (not used to name them).
    func describeMicrophoneVoices(_ prints: [String: [Float]], seconds: [String: Double], library: VoiceLibrary) {
        for (voice, vector) in prints.sorted(by: { $0.key < $1.key }) {
            let top = { (kind: TrackKind) in
                library.similarities(to: vector, kind: kind).prefix(3)
                    .map { "\($0.name) \(String(format: "%.2f", $0.similarity))" }.joined(separator: ", ")
            }
            report(String(format: "  %@ (%.1f min on the microphone): from a microphone [%@] · from calls and recordings [%@]",
                         voice, (seconds[voice] ?? 0) / 60, top(.microphone), top(.call)))
        }
    }

    /// Voice labels of one track made distinct from the other's ("M1", "M2"… in order of first speech).
    func relabeled(_ diarization: Diarization, prefix: String) -> Diarization {
        var labels: [String: String] = [:]
        for turn in diarization.turns where labels[turn.speaker] == nil { labels[turn.speaker] = "\(prefix)\(labels.count + 1)" }
        return Diarization(
            turns: diarization.turns.map { SpeakerTurn(speaker: labels[$0.speaker]!, start: $0.start, end: $0.end) },
            prints: Dictionary(uniqueKeysWithValues: diarization.prints.compactMap { key, value in labels[key].map { ($0, value) } }))
    }

    /// A track left empty or unreadable by the recording is skipped, not fatal: the other one still has the meeting.
    func readTrack(_ track: URL, to wav: URL, label: String) async -> Double? {
        do {
            return try await step(label) { try await inputs.extract(from: track, to: wav, start: nil, stop: nil) }
        } catch {
            report("\n⚠︎ \(track.lastPathComponent) skipped: \(error.localizedDescription)")
            return nil
        }
    }

    func temporaryWAV() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("notchscribe-\(UUID().uuidString).wav")
    }

    /// Never replaces an existing transcript (e.g. one made by vidscribe) unless asked to.
    func ensureWritable(_ outputDir: URL, force: Bool) throws {
        if !force && FileManager.default.fileExists(atPath: outputDir.appendingPathComponent("transcript.md").path) {
            throw CommandFailure("\(outputDir.path)/transcript.md already exists: not overwriting it (use --force, or -o for another folder)")
        }
    }

    func write(_ result: EngineResult, to outputDir: URL) throws {
        try MarkdownWriter.render(result).write(to: outputDir.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(result).write(to: outputDir.appendingPathComponent("engine.json"))

        let total = timings.values.reduce(0, +)
        report("\nDone: \(outputDir.path)/transcript.md")
        report(String(format: "  audio %.0f min · processing %.0f s (%.0f× real time) · %d words · %d voices · %d frames · peak memory %d MB",
                     result.duration / 60, total, result.duration / max(total, 0.1), result.words.count,
                     Set(result.turns.map(\.speaker)).count, result.frames.count, peakMemoryMB()))
        for (voice, named) in result.voiceNames.sorted(by: { $0.key < $1.key }) {
            switch named.basis {
            case .teamsBorder: report("  \(voice) → \(named.name) (speaking on screen, \(named.votes)/\(named.observed))")
            case .recorder: report("  \(voice) → \(named.name) (the recorder, \(named.votes)/\(named.observed))")
            case .onlyParticipant: report("  \(voice) → \(named.name) (the only other person on screen)")
            case .systemAudio: report("  \(voice) → system audio")
            case .ownMicrophone: report("  \(voice) → \(named.name) (the recorder's microphone)")
            case .checkedByHand: report("  \(voice) → \(named.name) (checked by hand)")
            case .mostOnMicrophone: report("  \(voice) → \(named.name) (speaks most on the microphone, to be checked)")
            case .voiceprint: report("  \(voice) → \(named.name) (by voice, similarity \(String(format: "%.2f", named.similarity ?? 0)))")
            }
        }
    }

    /// A video or audio file, e.g. an OBS recording: one mixed audio track, names read from the video.
    private func runRecording(_ options: TranscriptionRequest) async throws {
        let stem = options.media.deletingPathExtension().lastPathComponent
        let outputDir = options.outputBase.appendingPathComponent(stem)
        try ensureWritable(outputDir, force: options.force)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        let wav = temporaryWAV()
        defer { try? FileManager.default.removeItem(at: wav) }

        let duration = try await step("Audio extracted") {
            try await inputs.extract(from: options.media, to: wav, start: options.start, stop: options.stop)
        }
        // Video first: its frame buffers are gone before the speech models take their memory
        var scan = VideoScanResult(frames: [], speaking: [])
        if options.video {
            scan = try await step("Screenshots, OCR and who is speaking (Teams, Meet)") {
                try await inputs.scan(
                    media: options.media, from: options.start ?? 0, duration: duration,
                    interval: options.interval, outputDir: outputDir)
            }
        }
        let words = try await step("Transcription (Parakeet v3)") { try await speech.transcribe(wav: wav) }
        let diarization = await diarizeIfSpoken(wav: wav, words: words, speakers: options.speakers, label: "Who speaks when (FluidAudio)")
        let turns = diarization.turns

        let utterances = groupUtterances(assignSpeakers(words: words, turns: turns))
        let date = stem.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression).map { String(stem[$0]) }
        var voiceNames = completeTruncatedNames(
            nameVoices(turns: turns, samples: scan.speaking, recorder: options.me, participants: scan.participants),
            using: scan.namesSeen)
        var warnings: [String] = []
        if options.voices {
            // One track with everyone in it: the voices sound as in other mixed recordings and call tracks
            let source = recordingSource(options.media)
            let sourceDate = source.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression).map { String(source[$0]) }
            let recognition = useVoiceLibrary(
                names: voiceNames, diarization: diarization, kind: .mixed, source: source, date: date ?? sourceDate)
            (voiceNames, warnings) = (recognition.names, recognition.warnings)
        }
        let result = EngineResult(
            title: stem, date: date, duration: duration, offset: options.start ?? 0, words: words, turns: turns,
            utterances: utterances, voiceNames: voiceNames,
            speaking: scan.speaking,
            participants: options.voices ? storage.library().corrected(scan.participants) : scan.participants,
            recorder: options.me, frames: scan.frames,
            warnings: warnings, timings: timings)
        try write(result, to: outputDir)
    }

    /// A meeting package from the notch app: the recorder on mic.m4a, the others on call.m4a,
    /// screenshots and "who is lit in Teams" already sampled during the call.
    private func runPackage(_ options: TranscriptionRequest) async throws {
        let package = MeetingPackage(folder: options.media)
        let info = try package.readInfo()
        try ensureWritable(package.folder, force: options.force)
        let fileManager = FileManager.default
        let micVoice = "MIC"

        var duration = 0.0
        var warnings: [String] = []
        var callWords: [Word] = []
        var diarization = Diarization()
        var callRead = false
        let callFileExists = fileManager.fileExists(atPath: package.callURL.path)
        if callFileExists {
            let wav = temporaryWAV()
            defer { try? fileManager.removeItem(at: wav) }
            if let callDuration = await readTrack(package.callURL, to: wav, label: "Call audio extracted") {
                duration = callDuration
                callRead = true
                callWords = try await step("Call transcription (Parakeet v3)") { try await speech.transcribe(wav: wav) }
                diarization = await diarizeIfSpoken(
                    wav: wav, words: callWords, speakers: options.speakers, label: "Who speaks in the call (FluidAudio)")
            }
        }

        var micWords: [Word] = []
        var micDiarization = Diarization()
        var micRead = false
        if fileManager.fileExists(atPath: package.micURL.path) {
            let wav = temporaryWAV()
            defer { try? fileManager.removeItem(at: wav) }
            if let micDuration = await readTrack(package.micURL, to: wav, label: "Microphone audio extracted") {
                duration = max(duration, micDuration)
                micRead = true
                micWords = try await step("Microphone transcription (Parakeet v3)") { try await speech.transcribe(wav: wav) }
                if !info.headphones { micWords = removeEcho(micWords: micWords, callWords: callWords) }
                // Not only the recorder: in a meeting in person the people in the room speak into it too
                micDiarization = relabeled(
                    await diarizeIfSpoken(wav: wav, words: micWords, speakers: nil, label: "Who speaks on the microphone (FluidAudio)"),
                    prefix: microphoneVoicePrefix)
                let library = options.voices || info.voiceLibrary == true ? storage.library() : VoiceLibrary()
                if shouldSplitMicrophone(
                    prints: micDiarization.prints, seconds: secondsByVoice(micDiarization.turns), recorder: info.recorder,
                    library: library) {
                    let split = relabeled(
                        await diarizeIfSpoken(wav: wav, words: micWords, speakers: 2, label: "Two voices on the microphone? (FluidAudio)"),
                        prefix: microphoneVoicePrefix)
                    if splitFindsRecorder(
                        prints: split.prints, seconds: secondsByVoice(split.turns), recorder: info.recorder, library: library) {
                        micDiarization = split
                    }
                }
            }
        }
        guard callRead || micRead else { throw CommandFailure("No readable audio track in \(package.folder.path)") }
        warnings += info.audioWarnings(callRead: callRead, micRead: micRead, callFileExists: callFileExists)
        let turns = diarization.turns

        // The stretches the recorder kept out on purpose
        let muted = mutedStretches(MeetingPackage.readLines(MuteEntry.self, from: package.mutedURL), until: duration)
        if !muted.isEmpty {
            let times = muted.map { "\(formatTimestamp($0.start)) → \(formatTimestamp($0.end))" }.joined(separator: ", ")
            warnings.append(
                "\(info.recorder) muted notchscribe's microphone (\(times)): there their words, and those of the people in "
                    + "the room, were left out on purpose. In the call the others could hear them: do not guess what they said.")
        }

        // The stretches where macOS stopped the capture and the app started it again
        for part in package.parts() {
            let gap = Int((part.start - part.stoppedAt).rounded())
            warnings.append(
                "The recording stopped at \(formatTimestamp(part.stoppedAt)) for \(gap) seconds (\(part.reason)) "
                    + "and started again by itself: there is no audio in that stretch, do not guess what was said.")
        }

        let screen = await step("OCR of the screenshots") { inputs.readFrames(package) }
        let speaking = MeetingPackage.readLines(SpeakingSample.self, from: package.speakingURL)
        let markers = MeetingPackage.readLines(MarkerEntry.self, from: package.markersURL)

        var voiceNames = completeTruncatedNames(
            nameVoices(
                turns: turns, samples: speaking, recorder: info.recorder, participants: screen.participants,
                recorderOnOwnTrack: true),
            using: screen.namesSeen)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let date = formatter.string(from: info.started)
        let voicesOn = options.voices || info.voiceLibrary == true

        // Each voice on the microphone is the recorder, someone known or a stranger; with no voices told apart
        // (silence, or the diarizer failed) everything said into it is the recorder's, as before
        var micLabeled = micWords.map { (word: $0, speaker: micVoice) }
        var micTurns = turnsFromWords(micWords, speaker: micVoice)
        if micDiarization.turns.isEmpty {
            if !micWords.isEmpty {
                voiceNames[micVoice] = VoiceName(name: info.recorder, basis: .ownMicrophone, votes: 0, observed: 0)
            }
        } else {
            micLabeled = assignSpeakers(words: micWords, turns: micDiarization.turns)
            // Without headphones the call also reaches the microphone: its echo was removed, and so are its voices
            let talking = Set(micLabeled.map(\.speaker))
            micTurns = micDiarization.turns.filter { talking.contains($0.speaker) }
            let seconds = secondsByVoice(micTurns)
            let library = voicesOn ? storage.library() : VoiceLibrary()
            let recognition = nameMicrophoneVoices(
                prints: micDiarization.prints.filter { talking.contains($0.key) }, seconds: seconds,
                recorder: info.recorder, isCall: !callWords.isEmpty, library: library)
            voiceNames.merge(recognition.names) { _, mic in mic }
            warnings += recognition.warnings
            if voicesOn {
                describeMicrophoneVoices(micDiarization.prints, seconds: seconds, library: library)
                learnVoices(
                    recognition, prints: micDiarization.prints, seconds: seconds, kind: .microphone,
                    source: package.folder.lastPathComponent, date: date)
            }
        }
        if voicesOn {
            let recognition = useVoiceLibrary(
                names: voiceNames, diarization: diarization, kind: .call, source: package.folder.lastPathComponent, date: date)
            voiceNames = recognition.names
            warnings += recognition.warnings
        }
        let labeled = (assignSpeakers(words: callWords, turns: turns) + micLabeled).sorted { $0.word.start < $1.word.start }

        // The voices left without a name, for the app to group and name later (with the voice library only)
        let prints = !voicesOn ? [] :
            unknownVoices(diarization, named: Set(voiceNames.keys), kind: .call, recording: package.folder, date: date)
                + unknownVoices(
                    micDiarization, named: Set(voiceNames.keys), only: Set(micTurns.map(\.speaker)), kind: .microphone,
                    recording: package.folder, date: date)
        do {
            try storage.updateUnknown { $0.replace(recording: package.folder.path, with: prints) }
        } catch {
            report("⚠︎ unnamed voices not saved: \(error.localizedDescription)")
        }

        let result = EngineResult(
            title: info.title, date: date, duration: duration, offset: 0,
            words: labeled.map(\.word), turns: (turns + micTurns).sorted { $0.start < $1.start },
            utterances: groupUtterances(labeled), voiceNames: voiceNames, speaking: speaking,
            participants: voicesOn ? storage.library().corrected(screen.participants) : screen.participants,
            recorder: info.recorder, frames: screen.frames, markers: markers,
            warnings: warnings, timings: timings)
        try write(result, to: package.folder)
    }
}
