import Foundation

/// A call's note approved by the user, as it goes in the notes folder: the text, where it goes (`target`, inside
/// the folder) and the screenshots it shows (from the recording's folder to the notes folder).
public struct CallNote: Sendable {
    public struct Image: Sendable, Equatable {
        public var from: String
        public var to: String

        public init(from: String, to: String) {
            self.from = from
            self.to = to
        }
    }

    /// A decision taken (or put off, or left open) in the call: for the services that keep them apart (Notion)
    public struct Decision: Sendable, Equatable {
        public var title: String
        /// "taken", "postponed" or "open" (the Italian "presa", "rimandata", "aperta" of the drafts written before too)
        public var status: String
        public var detail: String?

        public init(title: String, status: String, detail: String? = nil) {
            self.title = title
            self.status = status
            self.detail = detail
        }
    }

    public var markdown: String
    public var target: String
    public var images: [Image]
    public var decisions: [Decision]

    public init(markdown: String, target: String, images: [Image], decisions: [Decision] = []) {
        self.markdown = markdown
        self.target = target
        self.images = images
        self.decisions = decisions
    }

    /// Writes the note, its transcript and its screenshots into `folder`, never replacing an existing file and never
    /// outside that folder. The transcript goes in `<project folder>/00_Transcriptions`, and the note links it in
    /// "References" ("Riferimenti" in Italian). Both get the call's facts as properties (day, time, length, project,
    /// who spoke, meeting), and the note is marked approved. `plain`: written as plain Markdown, with relative links
    /// instead of Obsidian's `[[…]]`. Returns where the note and the transcript went.
    public func save(
        from recording: MeetingPackage, in folder: URL, map: ProjectMap, plain: Bool = false, language: NoteLanguage = .english,
        createBase: Bool = true
    ) throws -> (note: URL, transcript: URL?) {
        let fileManager = FileManager.default
        let candidate = folder.appendingPathComponent(target)
        guard relativeFilePath(candidate, in: folder) != nil else { throw CocoaError(.fileWriteInvalidFileName) }
        let note = freeFileName(for: candidate)
        guard let notePath = relativeFilePath(note, in: folder) else { throw CocoaError(.fileWriteInvalidFileName) }
        let name = note.deletingPathExtension().lastPathComponent
        let engine = try? String(contentsOf: recording.folder.appendingPathComponent("transcript.md"), encoding: .utf8)
        let facts = callFacts(
            transcript: engine ?? "", folderName: recording.folder.lastPathComponent, notePath: notePath,
            windowTitles: (try? recording.readInfo())?.meetingWindowTitles ?? [], map: map)
        var text = markdown

        var transcript: (url: URL, relative: String, text: String)?
        if let engine {
            let url = freeFileName(for: folder.appendingPathComponent(transcriptionsFolder(forNote: notePath, map: map))
                .appendingPathComponent("\(name) (\(language.transcriptWord)).md"))
            if let path = relativeFilePath(url, in: folder) {
                transcript = (url, path, vaultTranscript(engine, note: name, facts: facts, language: language))
                text = linkingTranscript(text, transcript: url.deletingPathExtension().lastPathComponent, language: language)
            }
        }
        // Without a project of the map (the Inbox) the assistant's one stays
        var properties = noteCallProperties(facts, transcript: transcript?.url.deletingPathExtension().lastPathComponent)
        if transcript == nil { properties.append(("notchscribe", .text(CallKey.meetingTag))) }
        properties.append((CallKey.status.rawValue, .text(CallKey.approved)))
        text = settingProperties(text, properties)

        if plain {
            // The files written now win over the notes already there with the same name
            var names = NoteNames(scanning: folder)
            names.add(notePath)
            if let transcript { names.add(transcript.relative) }
            for image in images { names.add(image.to) }
            text = plainMarkdown(text, at: notePath, resolve: names.resolve)
            if let current = transcript {
                transcript?.text = plainMarkdown(current.text, at: current.relative, resolve: names.resolve)
            }
        }

        if let transcript {
            try fileManager.createDirectory(at: transcript.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(transcript.text.utf8).write(to: transcript.url, options: .withoutOverwriting)
        }
        do {
            try fileManager.createDirectory(at: note.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: note, options: .withoutOverwriting)
        } catch {
            if let transcript { try? fileManager.removeItem(at: transcript.url) }
            throw error
        }

        for image in images {
            let source = recording.folder.appendingPathComponent(image.from)
            let destination = folder.appendingPathComponent(image.to)
            guard fileManager.fileExists(atPath: source.path), !fileManager.fileExists(atPath: destination.path), relativeFilePath(destination, in: folder) != nil
            else { continue }
            try? fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fileManager.copyItem(at: source, to: destination)
        }
        if createBase { CallsBase.afterSave(in: folder, plain: plain) }
        return (note, transcript?.url)
    }
}

/// "Note.md" or, when taken, "Note (2).md", "Note (3).md"…
public func freeFileName(for url: URL) -> URL {
    guard FileManager.default.fileExists(atPath: url.path) else { return url }
    let base = url.deletingPathExtension().lastPathComponent
    let folder = url.deletingLastPathComponent()
    var counter = 2
    while true {
        let candidate = folder.appendingPathComponent("\(base) (\(counter)).md")
        if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        counter += 1
    }
}
