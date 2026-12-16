import AppKit
import ApplicationCore
import EngineCore
import EngineMac

@MainActor
final class VoiceActivity {
    /// Readings of the voices without a name started, so that only the last one's groups are shown
    fileprivate var voiceGroupsRead = 0
    /// The voices ignored since the app started: a reading begun before leaves them out
    fileprivate var ignoredVoices = Set<String>()
    /// Recordings whose voices are to be learned again, the one being learned first
    private var toLearn: [URL] = []
    private var learner: Task<Void, Never>?

    /// Process one recording at a time. If its transcript changes during a run,
    /// schedule one more pass without duplicating requests already waiting.
    func learn(in folders: [URL], using processing: Processing, then refresh: @escaping @MainActor () -> Void) {
        for folder in folders where !toLearn.dropFirst().contains(folder) { toLearn.append(folder) }
        guard learner == nil else { return }
        learner = Task { [weak self] in
            while let folder = self?.toLearn.first {
                do {
                    AppLog.write(try await processing.learnVoices(MeetingPackage(folder: folder)))
                } catch {
                    AppLog.write("voices not learned (\(folder.lastPathComponent)): \(error.localizedDescription)")
                }
                self?.toLearn.removeFirst()
                refresh()
            }
            self?.learner = nil
        }
    }
}

extension AppModel {
    /// Both the panel and Settings go through the same confirmation, only when turning it on.
    func setVoiceRecognition(_ enabled: Bool, for id: UUID) {
        if enabled {
            let alert = NSAlert()
            alert.messageText = "Enable the voice library for this preset?"
            alert.informativeText = "This preset will recognize speakers and store voiceprints on this Mac, including "
                + "voices without names. Ask everyone for explicit permission before each call. If anyone declines, "
                + "leave this off. Turning it off later does not delete saved voices."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Enable for this preset")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        guard !isRecording, let index = settings.presets.firstIndex(where: { $0.id == id }) else { return }
        change { $0.presets[index].recognizeVoices = enabled }
    }

    func refreshPeople() {
        let library = VoiceLibrary.load()
        if library.voices != people { people = library.voices }
        if library.corrections != nameCorrections { nameCorrections = library.corrections }
    }

    /// Fixes a person's name, or merges them into someone already known, after asking for the right name.
    /// The next transcripts write the new name even when the screen shows the old one.
    func renameVoice(_ name: String) {
        let alert = NSAlert()
        alert.messageText = "Rename \(name)"
        alert.informativeText = "From now on transcripts use the new name, even if the screen still shows this one. "
            + "If you type the name of someone already in the voice library, the two voices become one. "
            + "Transcripts already made don't change."
        let field = NSTextField(string: name)
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let newName = field.stringValue.trimmingCharacters(in: .whitespaces)
        do {
            let (changed, merged) = try VoiceLibrary.update { library in
                let merged = library.voices.contains { $0.name == newName }
                return (library.rename(name, to: newName), merged)
            }
            guard changed else { return }
            AppLog.write("voice library: \(name) → \(newName)\(merged ? ", merged into one person" : "")")
        } catch {
            phase = .failed("Can't save the voice library: \(error.localizedDescription)", folder: nil)
        }
        refreshPeople()
    }

    /// The groups with a voice of the recording shown: the ones "Who's this?" asks about after a recording.
    var voiceGroupsHere: [VoiceGroup] {
        guard let folder = shownFolder else { return [] }
        return voiceGroups.filter { group in group.voices.contains { $0.folder == folder } }
    }

    /// Reads again the voices without a name (in the background: one transcript per recording).
    func refreshVoiceGroups(including folder: URL? = nil) {
        let current = folder ?? shownFolder
        let tidy = !offline
        voiceActivity.voiceGroupsRead += 1
        let reading = voiceActivity.voiceGroupsRead
        Task.detached(priority: .userInitiated) {
            let (read, forget) = VoiceGroup.load(including: current, tidy: tidy)
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let forget { self.forgetVoiceprints(forget) }
                // A later reading began: its groups are newer
                guard reading == self.voiceActivity.voiceGroupsRead else { return }
                // A voice ignored while this reading went on stays out
                let groups = read.filter { !$0.voices.contains { self.voiceActivity.ignoredVoices.contains($0.key) } }
                guard self.voiceGroups != groups else { return }
                self.voiceGroups = groups
            }
        }
    }

    /// Re-read under the same lock used by the engine before deleting obsolete prints.
    private func forgetVoiceprints(_ keys: Set<String>) {
        do {
            try UnknownVoices.update { $0.remove(keys) }
        } catch {
            AppLog.write("voiceprints of unnamed voices not deleted: \(error.localizedDescription)")
        }
    }

    /// "Who's this?": names a voice without a name, in every recording where it was heard (the voices that sound like
    /// it), or only in the one shown. The transcripts and the draft take the name, and the engine learns the voice
    /// (if it talked at least a minute) so the next recordings recognize it: only from the recordings made with the
    /// voice library on, since the prints are biometric data.
    func nameVoices(_ group: VoiceGroup) {
        guard !group.voices.isEmpty else { return }
        let here = shownFolder
        let elsewhere = group.recordings.filter { $0 != here }
        let withLibrary = { (folder: URL) in (try? MeetingPackage(folder: folder).readInfo())?.voiceLibrary == true }

        let alert = NSAlert()
        let ownNames = group.voices.filter { $0.folder == here }.map(\.shownAs)
        alert.messageText = ownNames.isEmpty ? "Who's this voice?"
            : "\(ownNames.count > 1 ? "Who are" : "Who's") \(ownNames.joined(separator: " and "))?"
        var details = group.sample.isEmpty ? "" : "They said: “\(group.sample)”\n\n"
        if group.recordings.count > 1 || group.voices.count > 1 {
            details += "It sounds like the same voice in: " + group.voices.map { "\(VoiceGroup.when($0.folder)) (\($0.shownAs))" }
                .joined(separator: ", ") + ". Listen with ▶︎ before naming it.\n\n"
        }
        if let resembles = group.resembles { details += "It sounds a bit like \(resembles), but not enough to say so on its own.\n\n" }
        if group.onMicrophone { details += "They spoke into your microphone: someone in the room with you. " }
        if group.recordings.contains(where: withLibrary) {
            details += "If they spoke for at least a minute, notchscribe learns their voice (only on this Mac) "
                + "and recognizes it in the next recordings. "
        }
        details += "Notes already saved don't change."
        alert.informativeText = details
        let field = NSComboBox(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
        var known = Set(VoiceLibrary.load().voices.map(\.name))
        for folder in group.recordings {
            let markdown = (try? String(contentsOf: folder.appendingPathComponent("transcript.md"), encoding: .utf8)) ?? ""
            known.formUnion(voiceTable(markdown).values.filter { !$0.hasPrefix("Voice ") && !$0.hasPrefix("Voce ") })
        }
        field.addItems(withObjectValues: known.sorted())
        field.completes = true
        // Hearing the voice is what makes the name sure: each click plays another of its pieces
        let listen = ClosureButton(title: "▶︎ Play a clip") { [weak self] in self?.playVoices(group, again: true) }
        listen.isEnabled = group.voices.contains { !$0.clips.isEmpty }
        var views: [NSView] = [listen, field]
        // From a recording, the other recordings are named too only if wanted
        let everywhere = NSButton(
            checkboxWithTitle: elsewhere.count == 1 ? "Also in the other recording" : "Also in the other \(elsewhere.count) recordings",
            target: nil, action: nil)
        everywhere.state = .on
        if here != nil, !elsewhere.isEmpty { views.append(everywhere) }
        let accessory = NSStackView(views: views)
        accessory.orientation = .vertical
        accessory.alignment = .leading
        accessory.frame = NSRect(x: 0, y: 0, width: 300, height: CGFloat(views.count) * 31)
        alert.accessoryView = accessory
        alert.addButton(withTitle: "Name it")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate()
        let answer = alert.runModal()
        stopVoice()
        guard answer == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !name.hasPrefix("Voice "), !name.hasPrefix("Voce ") else { return }
        let chosen = group.voices.filter { here == nil || $0.folder == here || everywhere.state == .on }

        var named: [UnnamedVoice] = []
        for voice in chosen {
            let url = voice.folder.appendingPathComponent("transcript.md")
            do {
                let markdown = try String(contentsOf: url, encoding: .utf8)
                try namingVoice(markdown, label: voice.label, from: voice.shownAs, to: name).write(to: url, atomically: true, encoding: .utf8)
                named.append(voice)
                AppLog.write("voice \(voice.label) (\(voice.shownAs)) of \(voice.folder.lastPathComponent): is \(name)")
            } catch {
                AppLog.write("voice \(voice.label) of \(voice.folder.lastPathComponent) not named: \(error.localizedDescription)")
            }
        }
        guard !named.isEmpty else {
            phase = .failed("Can't write the transcript with the name \(name)", folder: here)
            return
        }
        forgetVoiceprints(Set(named.map(\.key)))
        if let here, named.contains(where: { $0.folder == here }) {
            transcript = TranscriptLine.load(from: MeetingPackage(folder: here))
            // The draft waiting for approval says the name too ("Voce 1" but not "Voce 10"), starting from the file
            // as it is now (the user may have changed it with "Open draft"); emptied or deleted there, it stays so
            if case .review(let shown, let reviewed) = phase, var draft = try? shown.reloadingMarkdown() {
                for voice in named where voice.folder == here {
                    let anonymous = try! NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: voice.shownAs) + #"(?!\d)"#)
                    draft.markdown = anonymous.stringByReplacingMatches(
                        in: draft.markdown, range: NSRange(draft.markdown.startIndex..., in: draft.markdown),
                        withTemplate: NSRegularExpression.escapedTemplate(for: name))
                }
                try? draft.markdown.write(to: draft.draftURL, atomically: true, encoding: .utf8)
                phase = .review(draft, folder: reviewed)
            }
        }
        refreshVoiceGroups()
        // The voice library off for a recording: its voices are named, not learned
        let learnable = named.map(\.folder).filter(withLibrary)
        if !learnable.isEmpty {
            voiceActivity.learn(in: learnable, using: services.processing) { [weak self] in self?.refreshPeople() }
        }
    }

    /// "Don't suggest it again": a voice not to propose again (noise, someone never to be named). Its voiceprint is
    /// deleted (only the recording and the label stay, so it is not collected again); it stays "Voice N" in the
    /// transcripts.
    func ignoreVoices(_ group: VoiceGroup) {
        do {
            try UnknownVoices.update { $0.ignore(Set(group.voices.map(\.key))) }
        } catch {
            phase = .failed("Can't delete the voiceprint: \(error.localizedDescription)", folder: nil)
            return
        }
        AppLog.write("unnamed voices not to suggest again, voiceprints deleted: \(group.voices.map { "\($0.folder.lastPathComponent) \($0.label)" }.joined(separator: ", "))")
        // A reading under way may have begun before: its groups must not show these voices again
        voiceActivity.ignoredVoices.formUnion(group.voices.map(\.key))
        voiceGroups.removeAll { $0.id == group.id }
    }

    /// Deletes a person's voiceprints from the library, after asking. Transcripts already written stay as they are.
    func forgetVoice(_ name: String) {
        let alert = NSAlert()
        alert.messageText = "Forget \(name)'s voice?"
        alert.informativeText = "Their voiceprints are deleted from this Mac. Transcripts already made don't change."
        alert.addButton(withTitle: "Forget")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            guard try VoiceLibrary.update({ $0.forget(name) }) else { return }
            AppLog.write("voice library: forgot \(name)")
        } catch {
            phase = .failed("Can't save the voice library: \(error.localizedDescription)", folder: nil)
        }
        refreshPeople()
    }
}
