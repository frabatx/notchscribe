import ApplicationCore
import EngineCore
import Foundation

extension AppModel {
    var selectedPreset: Preset {
        settings.presets.first { $0.id == settings.selectedPresetID } ?? settings.presets[0]
    }

    /// What will be recorded: the preset, with the source and the microphone chosen in the "Media" box
    var recordingPreset: Preset {
        var preset = selectedPreset
        settings.media?.apply(to: &preset)
        return preset
    }

    var selectedSource: SourceOption? {
        let display = services.devices.mainDisplay
        return sources.first { $0.matches(recordingPreset, mainDisplay: display) }
    }

    /// The preset brings its own source into the "Media" box; the microphone stays the one chosen there (it is the
    /// same whatever the preset).
    func select(preset: Preset) {
        settings.selectedPresetID = preset.id
        var choice = MediaChoice(preset)
        choice.microphoneID = settings.media?.microphoneID ?? preset.microphoneID
        settings.media = choice
        settingsStore.save(settings)
        media.refreshPreview { [unowned self] in self.recordingPreset }
    }

    /// While recording the recording goes on with the new microphone; before, the test listens to the new one.
    func select(microphoneID: String?) {
        var choice = settings.media ?? MediaChoice(selectedPreset)
        choice.microphoneID = microphoneID
        choice.microphoneName = microphones.first { $0.id == microphoneID }?.name
        settings.media = choice
        settingsStore.save(settings)
        let name = microphoneID == nil
            ? "Mac default (\(services.devices.name(of: services.devices.microphoneID(nil)) ?? "none"))"
            : microphones.first { $0.id == microphoneID }?.name ?? "chosen"
        if isRecording {
            switchRecording(to: "microphone \(name)")
        } else if media.testingMicrophone {
            media.testMicrophone(microphoneID)
        }
    }

    /// While recording the recording goes on with the new source, in the same files; before, the preview changes.
    func select(source: SourceOption) {
        var preset = recordingPreset
        source.apply(to: &preset)
        settings.media = MediaChoice(preset)
        settingsStore.save(settings)
        if isRecording {
            switchRecording(to: source.label)
        } else {
            media.refreshPreview { [unowned self] in self.recordingPreset }
        }
    }

    func toggleMicrophoneTest() {
        media.testingMicrophone ? media.stopMicrophoneTest() : media.testMicrophone(recordingPreset.microphoneID)
    }

    /// The preview runs only while it can be seen: the panel open on "Record", before recording. While recording
    /// the recorder's own pictures feed it; the microphone test never runs alongside a recording.
    func updateMedia() {
        if panelOpen && phase == .idle && panelTab == .record {
            media.startPreviews { [unowned self] in self.recordingPreset }
        } else {
            media.stopPreviews()
        }
        if !panelOpen || phase != .idle { media.stopMicrophoneTest() }
    }

    func select(captionLocale: String) {
        settings.liveCaptionLocale = captionLocale
        settingsStore.save(settings)
    }

    func refreshMicrophones() {
        microphones = services.devices.microphones()
        // The hidden warning comes back the next time that microphone goes missing
        if let hidden = hiddenMicrophoneNote, microphones.contains(where: { $0.id == hidden }) { setHiddenMicrophoneNote(nil) }
    }

    private var missingMicrophone: String? {
        guard let chosen = recordingPreset.microphoneID, !microphones.contains(where: { $0.id == chosen }) else { return nil }
        return chosen
    }

    /// The chosen microphone is not connected, in a few words ("RODE NT-USB not connected"); nil once clicked away.
    var microphoneNote: String? {
        guard let missing = missingMicrophone, missing != hiddenMicrophoneNote else { return nil }
        return "\(settings.media?.microphoneName ?? "The chosen microphone") not connected"
    }

    /// What it means, for the tooltip and the log.
    var microphoneNoteDetail: String {
        let used = services.devices.name(of: services.devices.microphoneID(nil)).map { "“\($0)”, the Mac default" } ?? "the Mac default"
        return "Recording with \(used). When you plug it back in, the recording goes back to it. Click to hide this warning."
    }

    /// A click on the warning: gone until that microphone is connected and goes missing again.
    func hideMicrophoneNote() {
        setHiddenMicrophoneNote(missingMicrophone)
    }

    func watchMicrophones() {
        microphoneObservation = services.devices.observeMicrophones { [weak self] in
            self?.refreshMicrophones()
            self?.followMicrophone()
        }
    }

    func refreshSources() async {
        guard !offline else { return }
        sources = await services.devices.sources()
    }
}
