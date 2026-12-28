import ApplicationCore
import EngineCore
import EngineMac
import Foundation

/// Only names and display metadata cross the UI boundary. Voiceprints stay in the local stores.
@MainActor final class DesktopPeople {
    struct Person: Encodable {
        let name: String
        let calls: Int
        let minutes: Double
        let aliases: [String]
    }
    struct Group: Encodable {
        let id, label, sample: String
        let resembles: String?
        let calls: Int
        let minutes: Double
        let here, canPlay, learns: Bool
    }
    struct Update: Encodable {
        let people: [Person]
        let groups: [Group]
        let message: String
    }
    struct Change: Decodable {
        let id: String
        let name: String
        let all: Bool
    }
    private var known: [KnownVoice] = []
    private var groups: [VoiceGroup] = []
    private let audio = MacAudioPlayback()
    private var order = VoiceClipOrder()
    private var timer: Task<Void, Never>?
    private var current: URL?
    private var busy = false

    func stop() {
        timer?.cancel()
        timer = nil
        audio.stop()
    }

    private func play(_ group: VoiceGroup, finished: @escaping @MainActor () -> Void) throws {
        guard let next = order.next(group: group.id, clips: group.voices.map(\.clips)) else {
            throw ProjectIssue("No clip is available.")
        }
        let voice = group.voices[next.voice]
        let recording = MeetingPackage(folder: voice.folder)
        let clip = next.clip
        guard clip.start.isFinite, clip.duration.isFinite, clip.duration > 0, clip.duration <= 10,
              try audio.play(voice.onMicrophone ? recording.micURL : recording.callURL, from: max(0, clip.start - 0.2))
        else { throw ProjectIssue("Cannot play this clip.") }
        timer = Task {
            try? await Task.sleep(for: .seconds(clip.duration + 0.4))
            guard !Task.isCancelled else { return }
            stop()
            finished()
        }
    }

    private func snapshot(_ folder: URL?, valid: @escaping (URL) -> Bool, message: String) async throws -> Update {
        let files = FileManager.default
        let root = DesktopMeetings.root
        let folders = files.fileExists(atPath: root.path)
            ? try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) : []
        let allowed = Set(folders.filter(valid).map(\.path))
        let here = folder.flatMap { allowed.contains($0.path) ? $0 : nil }
        let (library, loaded) = try await Task.detached(priority: .utility) {
            let library: VoiceLibrary
            do { library = try JSONDecoder().decode(VoiceLibrary.self, from: Data(contentsOf: VoiceLibrary.defaultURL)) }
            catch CocoaError.fileReadNoSuchFile { library = VoiceLibrary() }
            let groups = VoiceGroup.load(including: here, tidy: false, allowedFolders: allowed).groups
            return (library, groups)
        }.value
        current = here
        known = library.voices
        groups = loaded
        let people = known.map { person in
            Person(name: person.name, calls: Set(person.prints.map(\.source)).count,
                   minutes: person.prints.reduce(0) { $0 + $1.seconds } / 60,
                   aliases: library.corrections.filter { $0.value == person.name }.keys.sorted())
        }
        let rows = groups.compactMap { group -> Group? in
            guard let first = group.voices.first else { return nil }
            let selected = group.voices.first { $0.folder.path == here?.path }
            let voice = selected ?? first
            let label = voice.shownAs + " · " + (voice.onMicrophone ? "Mic" : "Call") + " · " + VoiceGroup.when(voice.folder)
            return Group(id: group.id, label: label, sample: voice.sample, resembles: group.resembles,
                         calls: group.recordings.count, minutes: group.minutes, here: selected != nil,
                         canPlay: group.voices.contains { !$0.clips.isEmpty },
                         learns: group.recordings.contains { (try? MeetingPackage(folder: $0).readInfo().voiceLibrary) == true })
        }
        return Update(people: people, groups: rows.sorted { $0.here && !$1.here }, message: message)
    }

    func handle(_ action: String, path: String, text: String, processing: Processing,
                valid: @escaping (URL) -> Bool, send: @escaping (String, URL, String) -> Void) {
        let root = DesktopMeetings.root
        stop()
        if action == "peopleStop" { send("clipEnded", root, ""); return }
        guard !busy else { return }
        // Start synchronously so a panel hide cannot race a queued playback request.
        if action == "peoplePlay" {
            do {
                guard !CommandLine.arguments.contains("--test-record"),
                      let change = try? JSONDecoder().decode(Change.self, from: Data(text.utf8)),
                      let group = groups.first(where: { $0.id == change.id }),
                      group.recordings.allSatisfy(valid) else { throw ProjectIssue("Recording unavailable.") }
                try play(group) { send("clipEnded", root, "") }
                send("clipPlaying", root, group.id)
            } catch { send("peopleFailed", root, "Could not play this clip. Check the recording and refresh.") }
            return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                guard !CommandLine.arguments.contains("--test-record") else { throw ProjectIssue("Unavailable in tests.") }
                let folder = path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true)
                var message = ""
                if action != "peopleList" {
                    let change = try JSONDecoder().decode(Change.self, from: Data(text.utf8))
                    switch action {
                    case "peopleRename", "peopleForget":
                        let name = action == "peopleRename" ? try VoiceReview.checkedName(change.name) : ""
                        try VoiceLibrary.update { library in
                            guard library.voices == known else { throw ProjectIssue("Library changed. Refresh first.") }
                            let ok = action == "peopleForget" ? library.forget(change.id) : library.rename(change.id, to: name)
                            if !ok { throw ProjectIssue("Check the name and try again.") }
                        }
                        message = "Library updated. Existing transcripts are unchanged."
                    default:
                        guard let group = groups.first(where: { $0.id == change.id }),
                              group.recordings.allSatisfy(valid), current?.path == folder?.path else {
                            throw ProjectIssue("Recording changed or busy. Refresh the list.")
                        }
                        if action == "peopleIgnore" {
                            try UnknownVoices.update { $0.ignore(Set(group.voices.map(\.key))) }
                            message = "Suggestion removed. The transcript is unchanged."
                        } else if action == "peopleName" {
                            let name = try VoiceReview.checkedName(change.name)
                            let chosen = group.voices.filter { change.all || $0.folder.path == current?.path }
                            guard !chosen.isEmpty else { throw ProjectIssue("Choose the recordings to update.") }
                            var learn = Set<URL>()
                            for voice in chosen {
                                if try VoiceReview.name(voice, as: name) { learn.insert(voice.folder) }
                                let update = try JSONEncoder().encode(["old": voice.shownAs, "name": name])
                                send("speakerNamed", voice.folder, String(decoding: update, as: UTF8.self))
                            }
                            if group.voices.count > 1 || FileManager.default.fileExists(atPath: UnknownVoices.defaultURL.path) {
                                try UnknownVoices.update { $0.remove(Set(chosen.map(\.key))) }
                            }
                            message = "Speaker named in the transcript. Saved notes are unchanged."
                            for url in learn {
                                guard valid(url), (try? MeetingPackage(folder: url).readInfo().voiceLibrary) == true else { continue }
                                do { _ = try await processing.learnVoices(MeetingPackage(folder: url)) }
                                catch { message = "Name saved. Voice learning failed. Check the recording’s audio." }
                            }
                        } else { throw ProjectIssue("Unknown voice action.") }
                    }
                }
                let result = try await snapshot(folder, valid: valid, message: message)
                send("people", root, String(decoding: try JSONEncoder().encode(result), as: UTF8.self))
            } catch {
                send("peopleFailed", root, (error as? ProjectIssue)?.errorDescription ??
                    "Could not finish the voice operation. Check access and refresh the list.")
            }
        }
    }
}
