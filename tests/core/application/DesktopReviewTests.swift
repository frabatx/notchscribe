import ApplicationCore
import EngineCore
import Foundation
import Testing

@Suite struct DesktopReviewTests {
    private func prepare(_ space: TestWorkspace) throws -> MeetingPackage {
        let recording = try space.meeting()
        for (file, text) in [
            "transcript.md": """
            ## Speaker Mapping
            | S1 (1.5 min) | Voice 1 | anonymous |
            | S2 (1.0 min) | Voice 10 | anonymous |
            ## Transcript
            **Voice 1** [00:01 → 00:11]
            : We will send the plan.
            **Voice 10** [00:11 → 00:15]
            : Approved today.
            """,
            "nota-bozza.md": "# Voice 1 meets Voice 10",
            "nota-bozza.json": #"{"target":"note.md"}"#,
        ] {
            try Data(text.utf8).write(to: recording.folder.appendingPathComponent(file))
        }
        return recording
    }

    @Test func namingOnlyUpdatesTheRightAnonymousVoice() throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let recording = try prepare(space)
        let voices = UnnamedVoice.load(from: recording, lines: TranscriptLine.load(from: recording))
        let voice = try #require(voices.first)
        #expect(voice.sample == "We will send the plan.")
        for invalid in ["Voice 3", "Voce 1", "A|B", "A\nB", ""] {
            #expect(throws: ProjectIssue.self) { try VoiceReview.name(voice, as: invalid) }
        }
        #expect(try !VoiceReview.name(voice, as: "Demo User"))
        #expect(TranscriptLine.load(from: recording).map(\.speaker) == ["Demo User", "Voice 10"])
        #expect(NoteDraft.load(from: recording)?.markdown == "# Demo User meets Voice 10")
        #expect(throws: ProjectIssue.self) { try VoiceReview.name(voice, as: "Changed") }
        var info = try recording.readInfo()
        info.voiceLibrary = true
        try recording.writeInfo(info)
        try NoteDraft.approveReview(in: recording, markdown: "# Saved note · Voice 10")
        let other = try #require(voices.last)
        #expect(try VoiceReview.name(other, as: "Speaker B"))
        #expect(try String(contentsOf: recording.folder.appendingPathComponent("note.md"), encoding: .utf8) == "# Saved note · Voice 10")
        #expect(NoteDraft.load(from: recording)?.markdown == "# Demo User meets Voice 10")
    }

    @Test func checkedTasksAppliedOnlyAfterApproval() async throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let recording = try prepare(space)
        var settings = Settings.defaults(in: space.folders())
        settings.recorderName = "Demo User"
        settings.tasksFolder = space.root.appendingPathComponent("Board").path
        let board = TaskBoard(folder: settings.boardFolder)
        let task = try board.add(BoardTask(title: "Sign off", labels: ["atlas"]))
        let routes = ReviewRoutes(settings: settings, historyURL: space.root.appendingPathComponent("history.json"))
        try FileManager.default.createDirectory(at: settings.notesFolder, withIntermediateDirectories: true)
        var choice = ReviewChoice()
        choice.mode = .obsidian
        choice.root = settings.notesFolder.path
        choice.markdown = "# Plan\nApproved today. Send plan."
        choice.project = ProjectFields(name: "Atlas", folder: "Atlas")
        choice.path = try await routes.plan(choice)
        choice.actions = try ReviewTasks.proposals("""
        {"tasks":[{"title":"Sign off"},{"title":"Send plan","person":"You","due":"2027-01-03"},
          {"title":"Send plan","person":"You"},{"title":"Book room","person":"Alex"}],
         "closes":[{"id":"TASK-1","why":"Approved today"},{"id":"TASK-99"}]}
        """, tag: "atlas", open: [task], owner: settings.recorderName)
        #expect(board.load() == [task])
        choice.title = "../bad"
        await #expect(throws: ProjectIssue.self) { try await routes.approve(in: recording, choice: choice) }
        #expect(board.load() == [task])
        choice.title = "Approved plan"
        let receipt = try await routes.approve(in: recording, choice: choice)
        #expect(receipt.problems.isEmpty)
        let result = try board.loadChecked()
        #expect(result.count == 3)
        #expect(result[0].isDone && result[0].description.contains("Approved today"))
        #expect(result[1].assignees == ["Demo User"] && result[1].status == BoardStatus.todo && result[1].due == "2027-01-03")
        #expect(result[2].assignees == ["Alex"] && result[2].status == BoardStatus.waiting)
        #expect(result.allSatisfy { $0.labels == ["atlas"] && $0.references.compactMap(BoardTask.notePath) == [receipt.location] })
        await #expect(throws: ProjectIssue.self) { try await routes.approve(in: recording, choice: choice) }
        #expect(board.load() == result)
    }

    @Test func changedTasksAreNeverClosedSilently() async throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let recording = try prepare(space)
        var settings = Settings.defaults(in: space.folders())
        settings.tasksFolder = space.root.appendingPathComponent("Board").path
        let board = TaskBoard(folder: settings.boardFolder)
        var task = try board.add(BoardTask(title: "Sign off", labels: ["atlas"]))
        let routes = ReviewRoutes(settings: settings, historyURL: space.root.appendingPathComponent("history.json"))
        var choice = ReviewChoice()
        choice.mode = .folder
        choice.title = "Demo"
        choice.markdown = "# Test"
        choice.root = settings.notesFolder.path
        choice.project = ProjectFields(name: "Atlas", folder: "Atlas")
        choice.path = "Atlas/Notes"
        choice.actions = try ReviewTasks.proposals(#"{"tasks":[],"closes":[{"id":"TASK-1"}]}"#,
                                                   tag: "atlas", open: [task], owner: "Demo")
        task.title = "A different task"
        try board.save(task)
        await #expect(throws: ProjectIssue.self) { try await routes.approve(in: recording, choice: choice) }
        #expect(!NoteDraft.hasDecision(in: recording))
        #expect(board.load().first?.isDone == false)
    }
}
