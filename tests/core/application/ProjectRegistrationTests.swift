import ApplicationCore
import EngineCore
import Foundation
import Testing

@Suite struct ProjectRegistrationTests {
    private let blank = ProjectMap(projects: [])
    private let fields = ProjectFields(name: "Atlas", client: "Acme", keywords: "Aurora, atlas, Aurora", folder: "Work/Atlas")

    private func draft(_ recording: MeetingPackage) throws -> NoteDraft {
        let json = """
        {"target":"Inbox/2026-01-03 - Demo.md","tasks":[{"title":"Send demo","project":"old"}],
         "projectSuggestion":{"name":"Atlas","folder":"Work/Atlas","client":"Acme","keywords":"Aurora"},
         "registration":{"name":"Untrusted","folder":"Untrusted"}}
        """
        try Data(json.utf8).write(to: recording.folder.appendingPathComponent("nota-bozza.json"))
        try Data("# Demo\n".utf8).write(to: recording.folder.appendingPathComponent("nota-bozza.md"))
        try Data("## Transcript\n\nA demo".utf8).write(to: recording.folder.appendingPathComponent("transcript.md"))
        return try #require(NoteDraft.load(from: recording))
    }

    @Test func firstCallCreatesOnlyNotesAndTranscriptsOnApproval() throws {
        for destination in [NoteDestination.obsidian, .folder] {
            let space = TestWorkspace()
            defer { space.remove() }
            let recording = try space.meeting()
            var settings = Settings.defaults(in: space.folders())
            settings.noteDestination = destination.rawValue
            let vault = settings.notesFolder
            var note = try draft(recording)
            #expect(note.registration == nil)
            #expect(note.projectSuggestion?.name == "Atlas")
            let registration = try ProjectRegistration.local(fields, in: vault, map: blank)
            note.registration = registration
            #expect(note.routed.folder == "Work/Atlas/Notes")
            #expect(note.routed.tasks.first?.project == "atlas")
            #expect(!FileManager.default.fileExists(atPath: vault.path))
            try note.write(in: recording)
            let reopened = try #require(NoteDraft.load(from: recording))
            #expect(reopened.registration == nil && reopened.projectSuggestion == note.projectSuggestion)
            let saved = try note.saveLocally(in: recording, settings: settings, projectMap: blank)
            #expect(saved.note.path.hasSuffix("/Work/Atlas/Notes/2026-01-03 - Demo.md"))
            let transcript = try #require(saved.transcript)
            #expect(transcript.path.contains("/Work/Atlas/00_Transcriptions/"))
            let files = try FileManager.default.contentsOfDirectory(atPath: vault.appendingPathComponent("Work/Atlas").path)
            #expect(Set(files) == Set(["Notes", "00_Transcriptions"]))
            let written = try String(contentsOf: saved.note, encoding: .utf8)
            #expect(written.contains("Atlas") && written.contains("Acme"))
            #expect(written.contains(destination.isPlain ? "../00_Transcriptions/" : "[[2026-01-03"))
            let map = try #require(ProjectMap.load(vault: vault))
            #expect(map.projects == [registration.project])
            #expect(map.guess(title: "Aurora weekly")?.project.noteFolder == "Work/Atlas/Notes")
            #expect(map.guess(title: "Atlas sync")?.project.name == "Atlas")
            #expect(throws: ProjectIssue.self) {
                try ProjectRegistration.local(fields, in: vault, map: map)
            }
        }
    }

    @Test func keepsItalianMapAndNestedProjectStructure() throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let vault = space.root
        let calls = vault.appendingPathComponent("Work/Atlas/05 - Call")
        try FileManager.default.createDirectory(at: calls, withIntermediateDirectories: true)
        let url = vault.appendingPathComponent(ProjectMap.italianNoteName)
        let original = "# I miei progetti\r\n## Parent\r\n- vault: Work\r\n- custom: untouched"
        try Data(original.utf8).write(to: url)
        let selection = try ProjectRegistration.local(fields, in: vault, map: ProjectMap.parse(original))
        #expect(selection.destination == "Work/Atlas/05 - Call")
        let updated = try selection.withRegisteredProject(in: vault) { $0 }
        let contents = try String(contentsOf: url, encoding: .utf8)
        #expect(contents.hasPrefix(original) && contents.contains("- cliente: Acme"))
        #expect(!FileManager.default.fileExists(atPath: vault.appendingPathComponent(ProjectMap.noteName).path))
        #expect(!FileManager.default.fileExists(atPath: vault.appendingPathComponent("Work/Atlas/Notes").path))
        let path = selection.destination + "/Demo.md"
        #expect(updated.project(ofNote: path)?.name == "Atlas")
        #expect(transcriptionsFolder(forNote: path, map: updated) == "Work/Atlas/00_Transcriptions")
        #expect(updated.project(ofNote: "Work/Elsewhere.md")?.name == "Parent")
    }

    @Test func preservesOtherEditsAndRestoresMapOnFailure() throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let vault = space.root
        let choice = try ProjectRegistration.local(fields, in: vault, map: blank)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        let directory = URL(fileURLWithPath: vault.path, isDirectory: true)
        #expect(try ProjectRegistration.local(fields, in: directory, map: blank) == choice)
        let url = ProjectMap.noteURL(vault: vault)
        let original = Data("## Beta\n- vault: Beta\n- custom: just added\n".utf8)
        try original.write(to: url)
        #expect(throws: CocoaError.self) {
            try choice.withRegisteredProject(in: vault) { _ in throw CocoaError(.fileWriteOutOfSpace) }
        }
        #expect(try Data(contentsOf: url) == original)
        #expect(!FileManager.default.fileExists(atPath: vault.appendingPathComponent("Work").path))
        let updated = try choice.withRegisteredProject(in: vault) { $0 }
        #expect(updated.projects.map(\.name) == ["Beta", "Atlas"])
        #expect(throws: ProjectIssue.self) { try choice.withRegisteredProject(in: vault) { _ in } }
    }

    @Test func rejectsUnsafePathsConflictsAndChangedDestination() throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let vault = space.root
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: vault.appendingPathComponent("Link"), withDestinationURL: vault.deletingLastPathComponent())
        for path in ["","../out","/outside","A/../B","C:\\dir","A/00_Transcriptions","Link/Test",".obsidian","team,other","CON","a\n## b"] {
            var input = fields
            input.folder = path
            #expect(throws: ProjectIssue.self) { try ProjectRegistration.local(input, in: vault, map: blank) }
        }
        let map = ProjectMap.parse("## Another\n- vault: Work/Atlas")
        #expect(throws: ProjectIssue.self) { try ProjectRegistration.local(fields, in: vault, map: map) }
        let reserved = ProjectMap.parse("## Other\n- vault: Work/Atlas/Notes")
        #expect(throws: ProjectIssue.self) { try ProjectRegistration.local(fields, in: vault, map: reserved) }
        let parent = ProjectMap.parse("## Other\n- vault: Work\n- notes folder: Atlas")
        #expect(throws: ProjectIssue.self) { try ProjectRegistration.local(fields, in: vault, map: parent) }
        let choice = try ProjectRegistration.local(fields, in: vault, map: blank)
        #expect(throws: ProjectIssue.self) { try choice.checkDestination(.defaults(in: space.folders())) }
        try FileManager.default.createSymbolicLink(at: ProjectMap.noteURL(vault: vault), withDestinationURL: vault.appendingPathComponent("absent"))
        #expect(throws: ProjectIssue.self) { try choice.withRegisteredProject(in: vault) { _ in } }
    }

    @Test func notionHintsAreScopedAndNeverWrittenToTheVault() throws {
        let space = TestWorkspace()
        defer { space.remove() }
        var settings = Settings.defaults(in: space.folders())
        settings.noteDestination = "notion"
        settings.notionDataSource = "calls"
        let schema = NotionSchema(title: "Name", types: ["Project": "select"])
        let registration = try ProjectRegistration.notion(fields, database: "calls", existing: [], schema: schema)
        #expect(registration.destination == "Atlas" && registration.fields.folder.isEmpty)
        #expect(throws: ProjectIssue.self) {
            try ProjectRegistration.notion(fields, database: "calls", existing: ["ATLAS"], schema: schema)
        }
        #expect(throws: ProjectIssue.self) {
            try ProjectRegistration.notion(fields, database: "calls", existing: [], schema: NotionSchema(title: "Title", types: [:]))
        }
        settings.rememberNotionProject(registration)
        let restored = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
        #expect(restored.notionMap(blank, available: ["Atlas"]).guess(title: "Aurora")?.project.client == "Acme")
        #expect(restored.notionMap(blank, available: []).projects.isEmpty)
        settings.notionDataSource = "other"
        #expect(throws: ProjectIssue.self) { try registration.checkDestination(settings) }
        #expect(settings.notionMap(blank, available: ["Atlas"]).projects.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: settings.notesFolder.path))
    }

    @Test func movingBetweenNotionProjectsUsesNamesInsteadOfLocalPaths() throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let note = try draft(space.meeting())
        let map = ProjectMap.parse("## Remote\n- tag: remote\n## Local\n- vault: Remote\n- tag: local")
        let moved = note.moved(toFolder: "Remote", map: map, notion: true)
        #expect(moved.tasks.first?.project == "remote")
        #expect(moved.moved(toFolder: "", map: map, notion: true).tasks.first?.project == nil)
        #expect(note.moved(toFolder: "Remote", map: map).tasks.first?.project == "local")
    }
}
extension ProjectRegistrationTests {
    @Test func desktopApprovalRegistersOnlyOnSaveAndSuggestsOnTheNextCall() async throws {
        for mode in [ReviewChoice.Mode.obsidian, .folder] {
            let space = TestWorkspace()
            defer { space.remove() }
            let package = try space.meeting()
            _ = try draft(package)
            let settings = Settings.defaults(in: space.folders())
            let vault = settings.notesFolder
            let files = FileManager.default
            try files.createDirectory(at: vault, withIntermediateDirectories: true)
            let history = space.root.appendingPathComponent("review.json")
            let routes = ReviewRoutes(settings: settings, historyURL: history)
            var choice = ReviewChoice()
            choice.mode = mode
            choice.root = vault.path
            choice.markdown = "# Draft\n\nApproved text"
            choice.title = "Launch plan"
            choice.project = fields
            choice.path = try await routes.plan(choice)
            #expect(choice.path == "Work/Atlas/Notes")
            #expect(!files.fileExists(atPath: ProjectMap.noteURL(vault: vault).path))
            #expect(!files.fileExists(atPath: vault.appendingPathComponent("Work").path))
            let receipt = try await routes.approve(in: package, choice: choice)
            #expect(receipt.location.hasSuffix("/Work/Atlas/Notes/2026-01-03 - Launch plan.md"))
            let text = try String(contentsOfFile: receipt.location, encoding: .utf8)
            #expect(text.contains("# Launch plan\n\nApproved text") && !text.contains("# Draft"))
            #expect(text.contains(mode == .folder ? "../00_Transcriptions/" : "[[2026-01-03"))
            #expect(NoteDraft.hasDecision(in: package))
            #expect(ReviewReceipt.load(package)?.location == receipt.location)
            await #expect(throws: ProjectIssue.self) { try await routes.approve(in: package, choice: choice) }

            var next = ReviewChoice()
            next.markdown = "# Aurora weekly"
            let another = MeetingPackage(folder: space.root.appendingPathComponent("2026-01-04 04-00-00"))
            let options = try await routes.catalog(for: another, choice: next)
            #expect(options.mode == mode && options.projects.first?.name == "Atlas")
            #expect(options.title == "Aurora weekly" && options.path == choice.path)
            #expect(options.prefix == "2026-01-04 - ")
            #expect(!options.folders.contains("Work/Atlas/00_Transcriptions"))
            #expect(options.folders.contains("Work/Atlas/Notes"))
            _ = try ReviewSuggestion.parse(#"{"path":"Work/Atlas/Notes","why":"Weekly meeting"}"#, catalog: options)
            _ = try ReviewSuggestion.parse(#"{"path":"Work/Atlas/Notes/Epics","why":"New subfolder"}"#, catalog: options)
            #expect(throws: ProjectIssue.self) {
                try ReviewSuggestion.parse(#"{"path":"../other","why":"untrusted"}"#, catalog: options)
            }
        }
    }

    @Test func pastedProjectDirectorySavesNoteAndTranscriptWithTrailingSeparator() async throws {
        for mode in [ReviewChoice.Mode.obsidian, .folder] {
            let space = TestWorkspace()
            defer { space.remove() }
            let package = try space.meeting()
            _ = try draft(package)
            let settings = Settings.defaults(in: space.folders())
            let vault = settings.notesFolder
            let folder = "Work/02 - Platform (Team)"
            try FileManager.default.createDirectory(at: vault.appendingPathComponent(folder), withIntermediateDirectories: true)
            let routes = ReviewRoutes(settings: settings, historyURL: space.root.appendingPathComponent("history.json"))
            var choice = ReviewChoice()
            choice.mode = mode
            choice.title = "Weekly sync"
            choice.markdown = "Reviewed"
            choice.path = mode == .obsidian ? folder + "/" : "Work\\02 - Platform (Team)\\"
            let receipt = try await routes.approve(in: package, choice: choice)
            let note = URL(fileURLWithPath: receipt.location)
            #expect(note.deletingLastPathComponent().standardizedFileURL.path == vault.appendingPathComponent(folder).standardizedFileURL.path)
            #expect(FileManager.default.fileExists(atPath: receipt.location))
            let transcripts = note.deletingLastPathComponent().appendingPathComponent(transcriptionsFolderName)
            #expect(try FileManager.default.contentsOfDirectory(atPath: transcripts.path).count == 1)
            #expect(ReviewReceipt.load(package)?.location == receipt.location)
            await #expect(throws: ProjectIssue.self) { try await routes.approve(in: package, choice: choice) }
        }
    }

    @Test func desktopManualFolderRejectsEscapesAndKeepsExistingNotes() async throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let package = try space.meeting()
        _ = try draft(package)
        let settings = Settings.defaults(in: space.folders())
        let vault = settings.notesFolder
        let folder = vault.appendingPathComponent("Manual")
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let existing = folder.appendingPathComponent("2026-01-03 - Demo.md")
        try Data("Original".utf8).write(to: existing)
        let routes = ReviewRoutes(settings: settings, historyURL: space.root.appendingPathComponent("history.json"))
        var choice = ReviewChoice()
        choice.mode = .folder
        choice.markdown = "Approved text"
        choice.title = "Demo"
        for path in ["../Other", "/absolute", "Manual/../Other", "Manual/00_Transcriptions",
                     "/", "\\", "C:\\Notes\\", "/absolute/", "../Other/", "Manual/../", "Manual/00_Transcriptions/"] {
            choice.path = path
            await #expect(throws: ProjectIssue.self) { try await routes.approve(in: package, choice: choice) }
        }
        choice.path = "Manual"
        choice.title = "../Danger"
        await #expect(throws: ProjectIssue.self) { try await routes.approve(in: package, choice: choice) }
        choice.title = "Demo"
        #if !os(Windows)
        let link = folder.appendingPathComponent(transcriptionsFolderName)
        try files.createSymbolicLink(at: link, withDestinationURL: space.root)
        await #expect(throws: ProjectIssue.self) { try await routes.approve(in: package, choice: choice) }
        try files.removeItem(at: link)
        #endif
        #expect(!NoteDraft.hasDecision(in: package))
        let receipt = try await routes.approve(in: package, choice: choice)
        #expect(receipt.location != existing.path)
        #expect(try String(contentsOf: existing, encoding: .utf8) == "Original")
        #expect(receipt.markdown == "# Demo\n\nApproved text")
        #expect(!files.fileExists(atPath: ProjectMap.noteURL(vault: vault).path))
    }
}
