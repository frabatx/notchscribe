import AppKit
import ApplicationCore
import EngineCore
import EngineMac

typealias AppRecorder = any MeetingRecorder<CGImage>

extension AppModel {
    private var recorder: AppRecorder? { capture.recorder }
    private var package: MeetingPackage? { recorder?.package }

    func toggleRecording() {
        Task { isRecording ? await stop() : await start() }
    }

    func start() async {
        guard !isBusy, !capture.starting else { return }

        prompt = nil
        let started = Date()
        let preset = recordingPreset
        do {
            let recorder = try await capture.start(
                in: URL(fileURLWithPath: settings.recordingsFolder), at: started,
                preset: preset, recorderName: settings.recorderName
            ) { recorder in
                wire(recorder)
                // Release the microphone test before opening the recording.
                media.clear()
                resetCallPeople()
                captions = LiveCaptions()
                return try await startCapture(recorder)
            }
            let folder = recorder.package.folder
            markers = 0
            transcript = []
            callMonitor.beganRecording()
            microphoneOff = false
            notePoints = NotePoints(folder: folder)
            markNote = ""
            phase = .recording(started: started)

            AppLog.write("recording started: \(preset.name), source \(selectedSource?.label ?? preset.source.label), "
                + "microphone \(services.devices.name(of: recorder.microphoneInUse) ?? "none"), in \(folder.path)")
            if let note = microphoneNote { AppLog.write("\(note): \(microphoneNoteDetail)") }
            checkDisk(folder)
        } catch {

            let permission = services.capture.permissionDenied(error)
            phase = .failed(
                permission ? Self.permissionMessage : "Can't record: \(error.localizedDescription)", folder: nil)
            AppLog.write("recording not started: \(error.localizedDescription)")
        }
    }

    /// Turns the microphone off or on again while recording, for what should not end up in the recording.
    func toggleMicrophone() {
        guard isRecording, recorder != nil else { return }
        microphoneOff.toggle()
        capture.setMicrophone(off: microphoneOff)

        AppLog.write(microphoneOff ? "microphone muted by the recorder" : "microphone unmuted")
    }

    /// ⭐ now, with the words written beside it if any: they go into the transcript for Claude to look at closely.
    func mark(note: String? = nil) {
        guard isRecording else { return }
        let note = note?.trimmingCharacters(in: .whitespaces)
        recorder?.mark(note: note?.isEmpty == false ? note : nil)
        markers += 1
        markNote = ""
        AppLog.write("moment marked\(note?.isEmpty == false ? ": \(note!)" : "")")
    }

    func stop() async {
        guard let (recorder, package) = await closeRecording("Closing the recording…") else { return }
        AppLog.write("recording stopped after \(Int(recorder.elapsed)) s, \(markers) marked moments")
        // Stopped by macOS and started again: the pieces become one call before anyone reads it
        if capture.part > 1 {
            phase = .processing("Joining the \(capture.part) pieces of the recording…")
            do {
                let pieces = try await services.capture.joinParts(package)
                AppLog.write("recording pieces joined: \(pieces), originals in \(package.piecesFolder.path)")
            } catch {
                AppLog.write("recording pieces not joined (\(error.localizedDescription)): the transcript will have only the first")
            }
        }
        // The points written during the call go with the recording, for its note
        savePoints(for: package.folder)
        notePoints = NotePoints()
        phase = .idle
        if queuesAfterStop { enqueue(package.folder, .transcribe) }
    }

    /// "Discard" in the panel, in the question when the call ends, or in the menu: the panel asks first. The
    /// countdown to stop by itself waits meanwhile, so the recording is not sent on while the user decides.
    func askDiscard() {
        guard isRecording else { return }
        prompt = nil
        cancelAutoStop()
        confirmingDiscard = true
    }

    /// The call was not worth keeping: the recording stops and its folder (audio, screenshots, captions, points)
    /// goes to the Trash, where it can still be recovered. Nothing is transcribed and nothing reaches the assistant.
    func discard() async {
        guard let (recorder, package) = await closeRecording("Discarding the recording…") else { return }
        notePoints = NotePoints()
        do {
            try services.trash(package.folder)
            AppLog.write("recording discarded after \(Int(recorder.elapsed)) s, in the Trash: \(package.folder.lastPathComponent)")
            phase = .idle
        } catch {
            AppLog.write("recording discarded, can't move it to the Trash (\(error.localizedDescription)): \(package.folder.path)")
            phase = .failed("It won't be transcribed, but it can't be moved to the Trash (\(error.localizedDescription)). "
                + "It's still in \(package.folder.path).", folder: nil)
        }
    }

    /// What "Stop" and "Discard" share: the capture ends and its files are closed.
    private func closeRecording(_ step: String) async -> (AppRecorder, MeetingPackage)? {
        guard isRecording, let recorder, let package else { return nil }
        prompt = nil
        keepOpen = false
        microphoneOff = false
        confirmingDiscard = false
        cancelAutoStop()
        phase = .processing(step)

        await capture.close()
        media.clear()
        return (recorder, package)
    }

    // MARK: - Changing source or microphone

    func switchRecording(to what: String) {
        guard let recorder, let package else { return }
        let preset = recordingPreset
        if preset.source == .audio { media.show(nil) }
        Task {
            do {
                let seen = try await recorder.switchTo(preset.captureInput)
                guard self.recorder === recorder, isRecording else { return }
                AppLog.write("while recording, switching to: \(what)")
                saveWindows(seen, in: package, source: preset.source.rawValue)
            } catch is CancellationError {
                return
            } catch {
                notify("Can't switch to \(what)", detail: error.localizedDescription, folder: package.folder)
                AppLog.write("switch while recording failed (\(what)): \(error.localizedDescription)")
            }
        }
    }

    /// While recording, headphones plugged in or taken off: the recording follows the microphone it should use
    /// now (the chosen one when it comes back, else the Mac's default), without stopping.
    func followMicrophone() {
        guard isRecording, let recorder else { return }
        let wanted = services.devices.microphoneID(recordingPreset.microphoneID)
        guard wanted != recorder.microphoneInUse else { return }
        switchRecording(to: "microphone \(services.devices.name(of: wanted) ?? "default") (microphones changed)")
    }

    // MARK: - Capture callbacks

    /// Every callback of a capture, for the first piece and the ones after.
    private func wire(_ recorder: AppRecorder) {
        recorder.onStop = { [weak self, weak recorder] error in
            Task { @MainActor in
                guard let self, let recorder, self.recorder === recorder else { return }
                self.recordingInterrupted(error)
            }
        }
        recorder.onWarning = { [weak self, folder = recorder.package.folder] message in
            Task { @MainActor in self?.notify(message: message, folder: folder) }
        }
        recorder.onSpeaker = { [weak self] name in
            Task { @MainActor in self?.sawOnScreen(name) }
        }
        recorder.onSample = { [weak self] sample in
            Task { @MainActor in self?.sawSpeaking(sample) }
        }
        recorder.onPreview = { [weak self] image in
            Task { @MainActor in self?.media.show(image) }
        }
        recorder.onLevels = { [weak self] microphone, call in
            Task { @MainActor in self?.media.setLevels(microphone: microphone, call: call) }
        }
        recorder.onWindows = { [weak self, package = recorder.package] seen in
            Task { @MainActor in self?.saveWindows(seen, in: package) }
        }
    }

    /// meeting.json keeps every window title seen (the meeting's name may show up only later), the first window
    /// recognized as the call's (it names the meeting) and the source.
    private func saveWindows(_ seen: WindowsSeen, in package: MeetingPackage, source: String? = nil) {
        guard var info = try? package.readInfo() else { return }
        let known = info.windowTitles ?? []
        info.windowTitles = known + seen.titles.filter { !known.contains($0) }
        if info.callWindow == nil { info.callWindow = seen.callWindow }
        if let source { info.source = source }
        try? package.writeInfo(info)
    }

    func checkRecording(callOn: Bool) {
        guard isRecording, let recorder else { return }
        let folder = recorder.package.folder
        capture.diskChecks += 1
        if capture.diskChecks % 20 == 0 { checkDisk(folder) }
        tell(capture.callAudio.update(count: recorder.callBuffersReceived, callOn: callOn), folder: folder)
    }

    /// A nearly full disk: said in the panel and in the log, once per recording.
    private func checkDisk(_ folder: URL) {
        guard !capture.lowDiskSaid, let free = freeDiskSpace(at: folder), let message = lowDiskWarning(freeBytes: free) else { return }
        capture.lowDiskSaid = true
        notify(message: message, folder: folder)
    }

    // MARK: - Live captions

    private func startCapture(_ recorder: AppRecorder) async throws -> WindowsSeen {
        captions.lines = []
        return try await recorder.start(localeID: settings.captionLocale) { [weak self] text, speaker, final in
            self?.caption(text, from: speaker, isFinal: final)
        }
    }

    private func caption(_ text: String, from speaker: String, isFinal: Bool) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // The final lines go on disk too: the assistants read what has been said so far (sottotitoli.jsonl)
        if isFinal, let recorder, let package {
            try? MeetingPackage.append(CaptionLine(time: recorder.elapsed, speaker: speaker, text: text), to: package.captionsURL)
        }
        let now = recorder?.elapsed ?? 0
        captions.receive(text, from: speaker, isFinal: isFinal, at: now, recorder: settings.recorderName)
    }

    private func sawSpeaking(_ sample: SpeakingSample) {
        captions.observe(sample, recorder: settings.recorderName)
    }

    // MARK: - Recovery after an interruption

    /// macOS stopped the capture. Not the user (from the system's screen recording indicator): it starts again by
    /// itself in the same folder, so the call stays one recording; the reason goes in the log and in the panel.
    func recordingInterrupted(_ error: Error) {
        guard isRecording, !capture.resuming, let package else { return }
        let byUser = services.capture.stoppedByUser(error)
        let disk = freeDiskSpace(at: package.folder).flatMap { free in
            free < lowDiskSpace ? " The disk is almost full (\(free / 1_000_000_000) GB free): macOS stops recordings to make room." : nil
        } ?? ""
        let reason = error.localizedDescription
        let code = (error as NSError).code
        AppLog.write("recording interrupted by macOS (\(byUser ? "from the system indicator, " : "")code \(code)): \(reason)\(disk)")

        let retry = capture.recover(
            byUser: byUser, reason: reason + disk,
            input: { (self.recordingPreset.captureInput, self.microphoneOff) },
            open: { next in
                self.wire(next)
                return try await self.startCapture(next)
            }
        ) { [self] result in
            switch result {
            case .success(let piece):
                let gap = Int((piece.start - piece.stoppedAt).rounded())
                notify("The recording stopped for \(gap) seconds and started again by itself",
                       detail: "\(piece.reason.prefix(1).uppercased() + piece.reason.dropFirst()). The call stays a single recording.",
                       folder: package.folder)
                AppLog.write("recording resumed by itself: part \(piece.part), from \(clock(piece.start))")
            case .failure(let error):
                AppLog.write("recording not resumed: \(error.localizedDescription)")
                prompt = "The recording stopped and can't be started again: \(error.localizedDescription)"
                Task { await stop() }
            }
        }
        if !retry {
            prompt = "The recording stopped: \(reason).\(disk)"
            Task { await stop() }
        }
    }
}
