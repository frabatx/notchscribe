import EngineCore
import Foundation

/// A note prepared by Claude and waiting for approval: its text, where it would go in the vault,
/// and which screenshots it would copy into the vault's image folder.
package struct NoteDraft: Equatable {
    package struct ImageCopy: Codable, Equatable {
        package var from: String
        package var to: String
    }

    /// A task Claude found in the call, waiting for the user to keep it for the board.
    package struct ProposedTask: Codable, Equatable, Identifiable {
        package var id = UUID()
        package var title: String
        package var person: String?
        package var project: String?
        package var due: String?
        package var quote: String?
        /// Ticked: goes on the board when the note is saved
        package var keep = true

        /// Who does it: one name, or more separated by commas (the same task for more people)
        package var people: [String] {
            (person ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }

        enum CodingKeys: String, CodingKey { case title, person, project, due, quote }
    }

    /// An open task of the board that the call shows done, decided otherwise or no longer needed: closed when the note
    /// is saved, only if the user ticks it.
    package struct ProposedClose: Codable, Equatable, Identifiable {
        /// "TASK-12"
        package var id: String
        package var why: String?
        package var quote: String?
        /// Ticked: closed when the note is saved (never by default)
        package var close = false

        enum CodingKeys: String, CodingKey { case id, why, quote }
    }

    /// A decision taken, put off or left open in the call (asked when the notes go to Notion, which keeps them apart).
    package struct CallDecision: Codable, Equatable, Hashable {
        package var title: String
        /// "taken", "postponed" or "open" (the Italian "presa", "rimandata", "aperta" of the drafts written before)
        package var status: String
        package var detail: String?
    }

    /// Another folder the assistant thinks could suit the note, and why.
    package struct Alternative: Codable, Equatable, Hashable {
        package var folder: String
        package var why: String?
    }

    private struct Plan: Codable {
        var target: String
        var projectSuggestion: ProjectFields?
        /// Why the assistant chose `target`'s folder
        var why: String?
        var alternatives: [Alternative]?
        var images: [ImageCopy]?
        var tasks: [ProposedTask]?
        var closes: [ProposedClose]?
        var decisions: [CallDecision]?
        /// The folder `target` and the images are relative to; nil: the notes folder
        var root: String?
        /// The board folder the tasks in `closes` are of (their numbers are the board's own)
        var board: String?
    }

    package var markdown: String
    /// Path of the note relative to `root` (the notes folder when nil)
    package var target: String
    package var projectSuggestion: ProjectFields?
    // Never decode approval from the assistant's JSON.
    package var registration: ProjectRegistration?
    package var why: String?
    package var alternatives: [Alternative] = []
    package var images: [ImageCopy]
    package var draftURL: URL
    package var tasks: [ProposedTask] = []
    package var closes: [ProposedClose] = []
    package var decisions: [CallDecision] = []
    package var root: URL?
    /// The board folder (standardized path) the open tasks given to the assistant came from: `closes` names tasks
    /// of that board. nil in the drafts written before
    package var board: String?
    /// Read from nota-bozza.md: from then on the file is the draft, and its going missing is not ignored
    package var fromFile = false

    /// The note's folder, relative to the notes folder
    package var folder: String { (target as NSString).deletingLastPathComponent }
    package var fileName: String { (target as NSString).lastPathComponent }

    package static func load(from package: MeetingPackage) -> NoteDraft? {
        let draftURL = package.folder.appendingPathComponent("nota-bozza.md")
        guard let markdown = try? String(contentsOf: draftURL, encoding: .utf8),
              let data = try? Data(contentsOf: package.folder.appendingPathComponent("nota-bozza.json")),
              let plan = try? JSONDecoder().decode(Plan.self, from: data)
        else { return nil }
        return NoteDraft(
            markdown: markdown, target: plan.target, projectSuggestion: plan.projectSuggestion,
            why: plan.why, alternatives: plan.alternatives ?? [],
            images: plan.images ?? [], draftURL: draftURL,
            tasks: mergingSameTask((plan.tasks ?? []).filter { !$0.title.trimmingCharacters(in: .whitespaces).isEmpty }),
            closes: (plan.closes ?? []).reduce(into: [ProposedClose]()) { kept, close in
                if close.id.hasPrefix("TASK-"), !kept.contains(where: { $0.id == close.id }) { kept.append(close) }
            },
            decisions: (plan.decisions ?? []).filter { !$0.title.trimmingCharacters(in: .whitespaces).isEmpty },
            root: plan.root.map { URL(fileURLWithPath: $0) }, board: plan.board, fromFile: true)
    }

    /// The tasks to close, if they are of the board in `folder`: TASK-1 of another board is another task. The
    /// drafts written before the board was kept with them are taken as of the board in use.
    package func closes(onBoard folder: String) -> [ProposedClose] {
        board == nil || board == folder ? closes : []
    }

    /// The same task for more people (the assistant writes one per person, each maybe naming the other: «Preparare
    /// con Melchior…» and «Preparare con Ferruccio…») as one task with all of them: their names in `person`,
    /// separated by commas, and the title without them; the project and the quote of the first, the earliest due date.
    /// The same title for two projects is two tasks.
    package static func mergingSameTask(_ tasks: [ProposedTask]) -> [ProposedTask] {
        var merged: [ProposedTask] = []
        for task in tasks {
            guard let index = merged.firstIndex(where: {
                sameTask($0.title, people: $0.people, task.title, people: task.people) && sameProject($0.project, task.project)
            })
            else {
                merged.append(task)
                continue
            }
            var people = merged[index].people
            for person in task.people where !people.contains(where: { sameName($0, person) }) { people.append(person) }
            merged[index].person = people.isEmpty ? nil : people.joined(separator: ", ")
            let title = taskTitle(merged[index].title, without: people)
            if !title.isEmpty { merged[index].title = title }
            if merged[index].project?.isEmpty ?? true { merged[index].project = task.project }
            if let due = task.due, merged[index].due.map({ due < $0 }) ?? true { merged[index].due = due }
            if merged[index].quote == nil { merged[index].quote = task.quote }
        }
        return merged
    }

    /// As the assistant left it, made safe: the paths inside the notes folder, the note a ".md", the pictures
    /// embedded by name (they keep working if the note moves), the alternatives other than its own folder.
    package func normalized() -> NoteDraft {
        var draft = self
        var target = cleanVaultPath(target)
        if target.isEmpty { target = "Note.md" }
        if !target.lowercased().hasSuffix(".md") { target += ".md" }
        draft.target = target
        draft.images = images.map { ImageCopy(from: cleanVaultPath($0.from), to: cleanVaultPath($0.to)) }
        draft.markdown = embedsByName(markdown, images: images.map(\.to))
        var seen: Set<String> = [draft.folder]
        draft.alternatives = alternatives
            .map { Alternative(folder: cleanVaultPath($0.folder), why: $0.why) }
            .filter { !$0.folder.isEmpty && seen.insert($0.folder).inserted }
        return draft
    }

    /// The note in another folder, same file name; its tasks take the label of the project that folder is in.
    package func moved(toFolder folder: String, map: ProjectMap, notion: Bool = false) -> NoteDraft {
        var draft = self
        draft.registration = nil
        let folder = cleanVaultPath(folder)
        draft.target = folder.isEmpty ? fileName : folder + "/" + fileName
        let project = notion ? map.projects.first { $0.name == folder } : map.project(ofNote: draft.target)
        if let tag = project?.tag, !tag.isEmpty {
            for index in draft.tasks.indices { draft.tasks[index].project = tag }
        } else if notion {
            for index in draft.tasks.indices { draft.tasks[index].project = nil }
        }
        return draft
    }

    /// An assistant may return a new name as the target instead of a suggestion. The user
    /// must still choose it before it can create a project page or a property option.
    func forNotion(available: [String], map: ProjectMap) -> NoteDraft {
        let known = available.contains(folder)
        var draft = moved(toFolder: known ? folder : "", map: map, notion: true)
        draft.alternatives.removeAll { !available.contains($0.folder) }
        if !known, !folder.isEmpty, draft.projectSuggestion?.name.isEmpty != false {
            draft.projectSuggestion = ProjectFields(name: folder)
        }
        return draft
    }

    /// Preview and save use the same path. Removing the registration restores the original draft.
    package var routed: NoteDraft {
        guard let registration else { return self }
        var draft = self
        draft.target = registration.destination + "/" + fileName
        draft.root = nil
        for index in draft.tasks.indices { draft.tasks[index].project = registration.project.tag }
        return draft
    }

    /// With the text of nota-bozza.md as it is on disk now: "Open draft" lets the user change it in another editor,
    /// and those changes win over the copy in memory. The file emptied, deleted or unreadable is an error, never a
    /// reason to use the copy in memory (the user may have emptied it on purpose, to keep its words from going out):
    /// only a draft never written to a file is used as it is.
    package func reloadingMarkdown() throws -> NoteDraft {
        let text: String
        do {
            text = try String(contentsOf: draftURL, encoding: .utf8)
        } catch {
            guard FileManager.default.fileExists(atPath: draftURL.path) else {
                if !fromFile { return self }
                throw DraftFileProblem.deleted
            }
            throw DraftFileProblem.unreadable(error.localizedDescription)
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DraftFileProblem.emptied }
        var draft = self
        draft.markdown = embedsByName(text, images: images.map(\.to))
        return draft
    }

    /// nota-bozza.md is not what the user left in the panel: nothing is saved from the copy in memory.
    package enum DraftFileProblem: LocalizedError {
        case emptied, deleted, unreadable(String)

        package var errorDescription: String? {
            switch self {
            case .emptied: "The draft file is empty: nothing was saved. Write the note in it again (Open draft), redo the draft or discard it."
            case .deleted: "The draft file was deleted: nothing was saved. Redo the draft or discard it."
            case .unreadable(let why): "Can't read the draft file (\(why)): nothing was saved."
            }
        }
    }

    /// Writes the draft back into the recording folder, as it is now.
    package func write(in package: MeetingPackage, replace: Bool = true) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let plan = Plan(
            target: target, projectSuggestion: projectSuggestion, why: why, alternatives: alternatives, images: images, tasks: tasks,
            closes: closes.isEmpty ? nil : closes, decisions: decisions.isEmpty ? nil : decisions, root: root?.path,
            board: board)
        let metadata = try encoder.encode(plan)
        let options: Data.WritingOptions = replace ? .atomic : .withoutOverwriting
        try Data(markdown.utf8).write(to: draftURL, options: options)
        do {
            try metadata.write(to: package.folder.appendingPathComponent("nota-bozza.json"), options: options)
        } catch {
            if !replace { try? FileManager.default.removeItem(at: draftURL) }
            throw error
        }
    }

    /// The note's file, once saved: `root`, or the notes folder.
    package func noteURL(notes: URL) -> URL {
        (root ?? notes).appendingPathComponent(target)
    }

    /// What became of a recording's draft: saved (where) or discarded. Without it the draft is still to be looked at.
    private struct Decision: Codable {
        var esito: String
        var nota: String?
        var quando: Date
    }

    private static func decisionURL(_ package: MeetingPackage) -> URL {
        package.folder.appendingPathComponent("nota-esito.json")
    }

    package static func decide(in package: MeetingPackage, savedAs note: URL?) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let decision = Decision(
            esito: note == nil ? "scartata" : "salvata", nota: note.map { $0.isFileURL ? $0.path : $0.absoluteString }, quando: Date())
        try? encoder.encode(decision).write(to: decisionURL(package), options: .atomic)
    }

    package static func hasDecision(in package: MeetingPackage) -> Bool {
        FileManager.default.fileExists(atPath: decisionURL(package).path)
    }

    /// A new draft of the same recording: it is to be looked at again.
    package static func forgetDecision(in package: MeetingPackage) {
        try? FileManager.default.removeItem(at: decisionURL(package))
    }

    package var callNote: CallNote {
        CallNote(markdown: markdown, target: target, images: images.map { CallNote.Image(from: $0.from, to: $0.to) },
                 decisions: decisions.map { CallNote.Decision(title: $0.title, status: $0.status, detail: $0.detail) })
    }

    /// Writes the note, its transcript and its screenshots into the notes folder (or the project's own `root`): see
    /// `CallNote.save`. `plain`: as plain Markdown, with relative links.
    package func save(
        package: MeetingPackage, notes: URL, map: ProjectMap, plain: Bool = false, language: NoteLanguage = .english, createBase: Bool = true
    ) throws -> (note: URL, transcript: URL?) {
        try callNote.save(from: package, in: root ?? notes, map: map, plain: plain, language: language, createBase: createBase)
    }
}

/// One paragraph of the transcript, for the preview in the panel.
package struct TranscriptLine: Identifiable, Equatable {
    package let id = UUID()
    package let speaker: String
    package let time: String
    package let text: String

    /// Reads the "## Transcript" section of the engine's transcript.md (the "## Trascrizione" of the ones written
    /// before, too); without it, the whole file.
    package static func load(from package: MeetingPackage) -> [TranscriptLine] {
        guard let text = try? String(contentsOf: package.folder.appendingPathComponent("transcript.md"), encoding: .utf8)
        else { return [] }
        let section = TranscriptFormat.heading(TranscriptFormat.transcript, in: text).map { String(text[$0.upperBound...]) } ?? text
        var lines: [TranscriptLine] = []
        var header: (speaker: String, time: String)?
        for line in section.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix("**"), let close = line.dropFirst(2).range(of: "**") {
                let speaker = String(line.dropFirst(2)[..<close.lowerBound])
                let rest = line[close.upperBound...]
                let time = rest.split(separator: "→").first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " [")) } ?? ""
                header = (speaker, time)
            } else if line.hasPrefix(": "), let current = header {
                lines.append(TranscriptLine(speaker: current.speaker, time: current.time, text: String(line.dropFirst(2))))
            }
        }
        return lines
    }
}

/// A voice of the last recording the engine could not name, for "Who's this?" in the panel.
package struct UnnamedVoice: Identifiable, Equatable {
    /// The engine's turns in engine.json: only these are read of it
    private struct Turns: Decodable { let turns: [SpeakerTurn] }

    /// The recording it was heard in
    package let folder: URL

    package var id: String { key }
    /// As `UnknownVoice.key`: the same voice in the store of the voices without a name
    package var key: String { "\(folder.path)|\(label)" }
    /// The engine's label ("M1" on the microphone, "S2" in the call)
    package let label: String
    /// How the transcript calls it ("Voice 1", or "Voce 1" in the transcripts written before)
    package let shownAs: String
    package let minutes: Double
    /// Something it said, to recognize it
    package let sample: String
    /// Where to hear it, in its own track (mic.m4a or call.m4a): its clearest turns first
    package var clips: [VoiceClip] = []
    package var onMicrophone: Bool { isMicrophoneVoice(label) }

    /// The anonymous voices of the Speaker Mapping that talked at least 15 seconds.
    package static func load(from package: MeetingPackage, lines: [TranscriptLine]) -> [UnnamedVoice] {
        guard let text = try? String(contentsOf: package.folder.appendingPathComponent("transcript.md"), encoding: .utf8)
        else { return [] }
        let row = try! NSRegularExpression(pattern: #"^\| (\S+) \(([0-9.]+) min\) \| ((?:Voice|Voce) \d+) \|"#, options: .anchorsMatchLines)
        let turns = (try? JSONDecoder().decode(Turns.self, from: Data(contentsOf: package.folder.appendingPathComponent("engine.json"))))?
            .turns ?? []
        return row.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            let part = { (i: Int) in String(text[Range(match.range(at: i), in: text)!]) }
            guard let minutes = Double(part(2)), minutes.isFinite, minutes >= 0.25 else { return nil }
            let said = lines.filter { $0.speaker == part(3) }
            let sample = (said.first { $0.text.split(separator: " ").count >= 4 } ?? said.first)?.text ?? ""
            return UnnamedVoice(
                folder: package.folder, label: part(1), shownAs: part(3), minutes: minutes, sample: String(sample.prefix(120)),
                clips: voiceClips(turns, label: part(1)))
        }
    }
}

/// Voices without a name that sound like the same person, in one recording or several: heard and named at once.
package struct VoiceGroup: Identifiable, Equatable {
    /// The most talkative first
    package let voices: [UnnamedVoice]
    /// The known person it sounds a bit like: a hint, never a name given
    package let resembles: String?

    package var id: String { voices.map(\.key).joined(separator: ",") }
    package var minutes: Double { voices.reduce(0) { $0 + $1.minutes } }
    package var onMicrophone: Bool { voices.first?.onMicrophone ?? false }
    package var sample: String { voices.first { !$0.sample.isEmpty }?.sample ?? "" }
    package var recordings: [URL] { voices.map(\.folder).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }

    /// "11/2 10:53" from the recording's folder name ("2026-11-02 10-53-02")
    package static func when(_ folder: URL) -> String {
        let name = folder.lastPathComponent
        guard name.count >= 16, let day = shortDay(String(name.prefix(10))) else { return name }
        let start = name.index(name.startIndex, offsetBy: 11)
        return day + " " + name[start..<name.index(start, offsetBy: 5)].replacingOccurrences(of: "-", with: ":")
    }

    /// The groups of every recording kept in the store of the voices without a name, and of `current` (whose
    /// voices without a print, e.g. recorded with the voice library off, come alone). A voice named in the
    /// meantime (by hand, with `voices --name`) is no longer in its transcript as "Voice N", and is left out.
    /// `tidy`: finds the prints that could never be shown again (so never deleted from People & voices): of the
    /// recordings deleted meanwhile, of the voices named by hand in their transcript, and of the voices ignored with
    /// version 1.0. Nothing is saved here: `forget` (nil when nothing is to go) is deleted on the main actor from the
    /// store read again (`AppModel.forgetVoiceprints`), where "Don't suggest it again" and "Who's this?" change it
    /// too, so no copy read before their change is saved over it. Not in the snapshots.
    package nonisolated static func load(including current: URL?, tidy: Bool = true,
                                          allowedFolders: Set<String>? = nil) -> (groups: [VoiceGroup], forget: Set<String>?) {
        let read = UnknownVoices.read()
        var store = read.store
        var forget: Set<String>?
        if tidy && allowedFolders == nil {
            let gone = store.printsToForget { recording in
                try? String(contentsOf: URL(fileURLWithPath: recording).appendingPathComponent("transcript.md"), encoding: .utf8)
            }
            store.remove(gone)
            if read.hadIgnoredPrints || !gone.isEmpty { forget = gone }
        }
        let library = VoiceLibrary.load()
        var folders = Set(store.proposable.map(\.recording))
        if let current { folders.insert(current.path) }
        if let allowedFolders { folders.formIntersection(allowedFolders) }
        var voices: [String: UnnamedVoice] = [:]
        for path in folders where FileManager.default.fileExists(atPath: path) {
            let package = MeetingPackage(folder: URL(fileURLWithPath: path))
            for voice in UnnamedVoice.load(from: package, lines: TranscriptLine.load(from: package)) { voices[voice.key] = voice }
        }
        let prints = store.proposable.filter { voices[$0.key] != nil }
        var groups = groupVoices(prints).map { members in
            VoiceGroup(voices: members.compactMap { voices[$0.key] }, resembles: closestKnown(to: members, library: library)?.name)
        }
        let grouped = Set(prints.map(\.key))
        let ignored = Set(store.ignored)
        groups += voices.values
            .filter { !grouped.contains($0.key) && !ignored.contains($0.key) && $0.folder.path == current?.path }
            .sorted { $0.label < $1.label }
            .map { VoiceGroup(voices: [$0], resembles: nil) }
        return (groups.sorted { $0.minutes > $1.minutes }, forget)
    }
}

extension NoteDraft {
    package init(markdown: String, target: String, images: [ImageCopy], draftURL: URL) {
        self.init(markdown: markdown, target: target, why: nil, images: images, draftURL: draftURL)
    }
}

/// "2026-10-27" → "10/27" this year, "10/27/2025" before.
package func shortDay(_ date: String) -> String? {
    let parts = date.split(separator: "-")
    guard parts.count == 3 else { return nil }
    let year = Calendar.current.component(.year, from: Date())
    return String(year) == parts[0] ? "\(parts[1])/\(parts[2])" : "\(parts[1])/\(parts[2])/\(parts[0])"
}
