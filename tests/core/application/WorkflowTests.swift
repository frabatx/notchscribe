import ApplicationCore
import EngineCore
import Foundation
import Testing

private struct ExampleSecret: SecretStore {
    let exists = true
    func read() -> String? { "sample" }
    func save(_ value: String) throws { Issue.record("Unexpected secret write") }
    func remove() throws { Issue.record("Unexpected secret removal") }
}

/// Script tool replies without looking up executables, reading credentials or starting a child process.
private actor ExampleTools: ToolRunner {
    let plugin: URL?
    let claudeCommand: ClaudeCommand
    let codexURL: URL?
    let engineURL: URL?
    let pythonURL: URL
    let codexModel: String? = nil
    struct Call: Sendable {
        let tool: String
        let arguments: [String]
        let key: String?
        let priority: ToolPriority
        let input: String?
    }
    private(set) var calls: [Call] = []
    private var failures: [(Int32, String)]

    init(root: URL, failures: [(Int32, String)] = []) throws {
        self.failures = failures
        plugin = root
        claudeCommand = .standard(root.appendingPathComponent("claude"))
        codexURL = root.appendingPathComponent("codex")
        engineURL = root.appendingPathComponent("engine")
        pythonURL = root.appendingPathComponent("python")
        for path in ["skills/note/SKILL.md", "skills/tasks/evidence.py"] {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: file)
        }
    }

    func execute(
        _ executable: URL, arguments: [String], in folder: URL, apiKey: String?, input: URL?,
        timeout: TimeInterval?, priority: ToolPriority, onLine: @escaping (String) -> Void
    ) async throws -> (status: Int32, lines: [String]) {
        calls.append(Call(tool: executable.lastPathComponent, arguments: arguments, key: apiKey, priority: priority,
                          input: try input.map { try String(contentsOf: $0, encoding: .utf8) }))
        if !failures.isEmpty {
            let (code, message) = failures.removeFirst()
            return (code, [message])
        }
        if arguments.contains("acceptEdits") || arguments.contains("workspace-write") {
            let trial = arguments.contains(where: { $0.contains("frames/frame_000240.jpg") })
            let plan = trial
                ? #"{"target":"Meetings/Demo.md","images":[],"root":"/Unexpected","closes":[{"id":"TASK-1"}]}"#
                : #"{"target":"Meetings/Demo.md","images":[]}"#
            try Data(plan.utf8).write(to: folder.appendingPathComponent("nota-bozza.json"))
            try Data("# Demo".utf8).write(to: folder.appendingPathComponent("nota-bozza.md"))
        }
        switch executable {
        case engineURL:
            onLine("processing\rfinished")
            try "Sample".write(to: folder.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
            return (0, [])
        case claudeCommand.executable:
            return (0, [#"{"result":"reply"}"#])
        case codexURL:
            return (0, [#"{"type":"item.completed","item":{"type":"agent_message","text":"fallback"}}"#])
        case pythonURL: return (0, ["line1", "line2"])
        default: throw CocoaError(.fileNoSuchFile)
        }
    }
}

@MainActor
private final class ExampleHost: RecordingWorkspace, NotificationService {
    var jobs = RecordingJobs()
    var drafts: [PendingDraft] = []
    var settings: Settings
    var isRecording = true
    var events: [String] = []
    let map = ProjectMap(projects: [])
    let folders: UserFolders

    init(_ folders: UserFolders) {
        self.folders = folders
        settings = Settings.defaults(in: folders)
        settings.recorderName = "Host"
    }
    func noteContext(for package: MeetingPackage, info: MeetingInfo) -> Processing.NoteContext {
        if info.example == true { Issue.record("The trial requested real workspace data") }
        return Processing.noteContext(for: package, info: info, settings: settings, map: map,
                               folderChoicesURL: folders.support.appendingPathComponent("choices.json"),
                               notionProjects: [], board: TaskBoard(folder: folders.tasks))
    }
    func transcriptReady(in folder: URL, lines: [TranscriptLine]) { events.append("transcript") }
    func draftReady(in folder: URL) { events.append("draft") }
    func jobFailed(_ job: RecordingJob, title: String, message: String) { events.append("failed") }
    func setUp(onOpen: @escaping (URL) -> Void) {}
    func post(title: String, body: String, folder: URL) { events.append(title) }

    func waitForQueue() async throws {
        for _ in 0..<400 {
            if jobs.next == nil { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("The simulated queue did not drain")
    }
}

@MainActor
@Suite struct WorkflowTests {
    @Test func sampleSearchRejectsGuessesAndExternalPaths() async throws {
        for request in [#"{"root":"/outside"}"#, #"{"query":"no match"}"#,
                        #"{"project":"Orbit","query":"launch","transcripts":true}"#] {
            var turns = 0
            await #expect(throws: ProjectIssue.self) {
                try await MeetingCheck.run(plain: false) { prompt in
                    turns += 1
                    #expect(!prompt.contains(NSHomeDirectory()))
                    if turns == 1 { return request }
                    return #"{"code":"guessed","seconds":0}"#
                }
            }
            #expect(turns == (request.contains("Orbit") ? 2 : 1))
        }
    }

    @Test func setupProbeChecksTheSelectedTranscriptAndTimestamp() async throws {
        for plain in [true, false] {
            let result = try await MeetingCheck.run(plain: plain) { prompt in
                if prompt.hasPrefix("Meeting search exercise.") {
                    return #"{"project":"Orbit","query":"launch","transcripts":true}"#
                }
                #expect(!prompt.contains("POSTPONED"))
                let data = Data(try #require(prompt.split(separator: "\n").last).utf8)
                let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
                let match = try #require((object["results"] as? [[String: Any]])?.first)
                let quote = try #require((match["quotes"] as? [[String: Any]])?.first)
                let text = try #require(quote["text"] as? String)
                let code = try #require(text.dropLast().split(separator: " ").last)
                let seconds = try #require(quote["time"] as? Int)
                let answer = #"{"code":"\#(code)","seconds":\#(seconds)}"#
                return plain ? answer : "```json\n\(answer)\n```"
            }
            #expect(result.hasPrefix("Found Orbit"))
        }
    }

    @Test func registeredProjectsReachTheNextDraftWithBothAssistants() async throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let package = try space.meeting()
        let host = ExampleHost(space.folders())
        let tools = try ExampleTools(root: space.root)
        let processing = Processing(tools: tools, log: { _ in })
        let fields = ProjectFields(name: "Atlas", keywords: "Aurora", folder: "Work/Atlas")
        let vault = host.settings.notesFolder
        let registration = try ProjectRegistration.local(fields, in: vault, map: host.map)
        try registration.withRegisteredProject(in: vault) { _ in }
        let map = try #require(ProjectMap.load(vault: vault))
        let schema = NotionSchema(title: "Name", types: ["Project": "select"])
        let remote = try ProjectRegistration.notion(ProjectFields(name: "Delta", keywords: "Aurora"),
                                                    database: "calls", existing: [], schema: schema)
        host.settings.notionDataSource = "calls"
        host.settings.rememberNotionProject(remote)
        var info = try package.readInfo()
        info.windowTitles = ["Aurora weekly | Microsoft Teams"]
        for destination in [NoteDestination.obsidian, .notion] {
            host.settings.noteDestination = destination.rawValue
            let context = Processing.noteContext(for: package, info: info, settings: host.settings,
                map: map, folderChoicesURL: space.root.appendingPathComponent("choices.json"),
                notionProjects: ["Delta"], board: TaskBoard(folder: space.folders().tasks))
            for assistant in ["claude", "codex"] {
                let draft = try await processing.draftNote(package, info: info, context: context, assistant: assistant,
                                                           secret: ExampleSecret(), notifications: host)
                let calls = await tools.calls
                let prompt = try #require(calls.last).arguments.joined(separator: " ")
                #expect(prompt.contains("projectSuggestion"))
                if destination == .notion {
                    #expect(prompt.contains("Delta") && !prompt.contains("Atlas"))
                    #expect(draft.folder.isEmpty && draft.projectSuggestion?.name == "Meetings")
                    #expect(draft.registration == nil)
                } else {
                    #expect(prompt.contains("Work/Atlas/Notes") && !prompt.contains("Delta"))
                    #expect(draft.folder == "Meetings")
                }
            }
        }
    }

    @Test func newInstallsOptInToBackgroundChecksAndVoiceRecognition() throws {
        let space = TestWorkspace()
        defer { space.remove() }
        var settings = Settings.defaults(in: space.folders())
        #expect(!settings.checksBoard)
        #expect(settings.presets.allSatisfy { $0.recognizeVoices != true })
        for choice in [true, false, nil] as [Bool?] {
            settings.boardCheck = choice
            let loaded = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
            #expect(loaded.checksBoard == (choice ?? true))
        }
    }

    @Test func setupTrialSkipsPersonalContextForBothAssistants() async throws {
        for assistant in ["claude", "codex"] {
            let space = TestWorkspace()
            defer { space.remove() }
            let package = try space.meeting()
            var info = try package.readInfo()
            info.example = true
            try package.writeInfo(info)
            let tools = try ExampleTools(root: space.root)
            let host = ExampleHost(space.folders())
            host.settings.assistant = assistant
            host.settings.vaultFolder = space.root.appendingPathComponent("PersonalNotes").path
            try FileManager.default.createDirectory(at: host.settings.notesFolder, withIntermediateDirectories: true)
            let workflow = RecordingWorkflow(processing: Processing(tools: tools, log: { _ in }),
                                             secret: ExampleSecret(), notifications: host)
            workflow.enqueue(package.folder, .draft, in: host)
            try await host.waitForQueue()
            let calls = await tools.calls
            #expect(calls.map(\.tool) == [assistant])
            let args = try #require(calls.first).arguments.joined(separator: " ")
            #expect(args.contains("frames/frame_000240.jpg"))
            #expect(!args.contains("PersonalNotes"))
            #expect(!args.contains("--plugin-dir"))
            #expect(!args.contains("SKILL.md"))
            #expect(!args.contains("read anywhere"))
            let draft = try #require(NoteDraft.load(from: package))
            #expect(draft.board == nil && draft.root == nil && draft.closes.isEmpty)
            #expect(host.drafts.count == 1)
        }
    }

    @Test func unreadableSettingsArePreservedAndAnnouncedOnce() throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let folders = space.folders()
        let store = SettingsStore(folders: folders, log: { _ in })
        var settings = store.load()
        #expect(store.firstRun)
        settings.recorderName = "Demo"
        store.save(settings)
        let reopened = SettingsStore(folders: folders, log: { _ in })
        #expect(reopened.load().recorderName == "Demo")
        #expect(!reopened.firstRun)
        try Data("broken".utf8).write(to: folders.settings)
        let defaults = reopened.load()
        #expect(defaults.notesFolder == folders.notes)
        #expect(store.takeBrokenCopy() == nil)
        let copy = try #require(reopened.takeBrokenCopy())
        #expect(try Data(contentsOf: copy) == Data("broken".utf8))
        #expect(reopened.takeBrokenCopy() == nil)
        #expect(try JSONDecoder().decode(Settings.self, from: Data(contentsOf: folders.settings)).presets == defaults.presets)
    }

    @Test func emptyBoardSkipsEvidenceCollectionAndAssistant() async throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let tools = try ExampleTools(root: space.root)
        let processing = Processing(tools: tools, log: { _ in })
        let result = try await processing.reviewBoard(
            TaskBoard(folder: space.folders().tasks), from: "2026-01-03", to: "2026-01-04",
            person: "Host", language: .english, secret: ExampleSecret(), assistant: nil)
        #expect(result.proposals.isEmpty)
        #expect(await tools.calls.isEmpty)
    }

    @Test func desktopReviewRequiresExplicitConsentAndProtectsExistingFiles() async throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let package = try space.meeting()
        let tools = try ExampleTools(root: space.root)
        let host = ExampleHost(space.folders())
        host.settings.assistant = "claude"
        let workflow = RecordingWorkflow(processing: Processing(tools: tools, log: { _ in }),
                                         secret: ExampleSecret(), notifications: host, mode: .review)
        workflow.enqueue(package.folder, .transcribe, in: host)
        try await host.waitForQueue()
        #expect(host.events == ["transcript", "Transcript ready"])
        let first = await tools.calls
        #expect(first.map(\.tool) == ["engine"])
        #expect(!first[0].arguments.contains("--force"))
        workflow.enqueue(package.folder, .draft, in: host)
        try await host.waitForQueue()
        #expect(await tools.calls.count == 1) // no spoken lines yet
        let text = """
        ## Frames
        **Private** [00:01 → 00:02]
        : Private screen text
        ## Transcript
        **Speaker** [00:02 → 00:04]
        : Launch on Monday
        ## Appendix
        **Private** [00:01 → 00:02]
        : Private screen text at the end
        """
        try Data(text.utf8).write(to: package.folder.appendingPathComponent("transcript.md"))
        try MeetingPackage.append(MarkerEntry(time: 2, note: "Schedule"), to: package.markersURL)
        var points = NotePoints(folder: package.folder)
        points.text = "Include timing"
        try points.save(for: package.folder)
        workflow.enqueue(package.folder, .draft, in: host)
        workflow.enqueue(package.folder, .draft, in: host)
        try await host.waitForQueue()
        let calls = await tools.calls
        #expect(calls.map(\.tool) == ["engine", "claude"])
        let call = try #require(calls.last)
        let input = try #require(call.input)
        #expect(input.contains("Launch on Monday") && input.contains("Schedule") && input.contains("Include timing"))
        #expect(!input.contains("Private screen") && !input.contains(package.folder.path))
        #expect(!call.arguments.joined().contains("Launch on Monday") && call.arguments.contains("--safe-mode"))
        #expect(NoteDraft.load(from: package)?.markdown == "reply")
        let saved = package.folder.appendingPathComponent("note.md")
        #expect(!FileManager.default.fileExists(atPath: saved.path))
        #expect(throws: (any Error).self) { try NoteDraft.approveReview(in: package, markdown: "  ") }
        try NoteDraft.approveReview(in: package, markdown: "# Edited")
        #expect(throws: (any Error).self) { try NoteDraft.approveReview(in: package, markdown: "# Replace") }
        workflow.enqueue(package.folder, .draft, in: host)
        try await host.waitForQueue()
        #expect(await tools.calls.count == 2)
        #expect(try String(contentsOf: saved, encoding: .utf8) == "# Edited")
    }

    @Test func desktopReviewDoesNotSwitchProvidersOnFailure() async throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let package = try space.meeting()
        try Data("## Transcript\n**Speaker** [00:01 → 00:04]\n: Hello".utf8)
            .write(to: package.folder.appendingPathComponent("transcript.md"))
        let tools = try ExampleTools(root: space.root, failures: [(1, "not logged in")])
        let host = ExampleHost(space.folders())
        host.settings.assistant = "claude"
        let workflow = RecordingWorkflow(processing: Processing(tools: tools, log: { _ in }),
                                         secret: ExampleSecret(), notifications: host, mode: .review)
        workflow.enqueue(package.folder, .draft, in: host)
        try await host.waitForQueue()
        #expect(await tools.calls.map(\.tool) == ["claude"])
        #expect(host.events.last == "failed")
        #expect(NoteDraft.load(from: package) == nil)
    }

    @Test func transcriptThenDraftSurvivesRestartUntilApproval() async throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let package = try space.meeting()
        let tools = try ExampleTools(root: space.root)
        let host = ExampleHost(space.folders())
        let workflow = RecordingWorkflow(processing: Processing(tools: tools, log: { _ in }),
                                         secret: ExampleSecret(), notifications: host)
        workflow.enqueue(package.folder, .transcribe, in: host)
        workflow.enqueue(package.folder, .transcribe, in: host)
        try await host.waitForQueue()
        #expect(host.events == ["transcript", "Note ready to review", "draft"])
        let calls = await tools.calls
        #expect(calls.map(\.tool) == ["engine", "claude"])
        #expect(calls.first?.priority == .utility)
        #expect(calls.allSatisfy { $0.key == nil })
        let notes = host.settings.notesFolder
        let drafts = PendingDraft.load(in: host.folders.recordings, notes: notes)
        let pending = try #require(drafts.first)
        let original = try #require(host.drafts.first)
        #expect(MeetingPackage.sameFolder(pending.folder, original.folder))
        #expect(pending.draft.markdown == original.draft.markdown)
        #expect(pending.draft.target == original.draft.target)
        #expect(pending.draft.board == original.draft.board)
        #expect(!FileManager.default.fileExists(atPath: pending.draft.noteURL(notes: notes).path))
        let saved = try pending.draft.saveLocally(in: package, settings: host.settings, projectMap: host.map)
        NoteDraft.decide(in: package, savedAs: saved.note)
        #expect(try String(contentsOf: saved.note, encoding: .utf8).contains("# Demo"))
        #expect(NoteDraft.hasDecision(in: package))
        #expect(PendingDraft.load(in: host.folders.recordings, notes: notes).isEmpty)
    }

    @Test func approvalRespectsEditsUncheckedTasksAndBoardChanges() throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let package = try space.meeting()
        let settings = ExampleHost(space.folders()).settings
        let plan = """
            {"target":"Demo.md","board":"first","closes":[{"id":"TASK-1"}],
             "tasks":[{"title":"Send report"},{"title":"Already open"},{"title":"Skip this"}]}
            """
        let md = package.folder.appendingPathComponent("nota-bozza.md")
        try plan.write(to: package.folder.appendingPathComponent("nota-bozza.json"), atomically: true, encoding: .utf8)
        try "First".write(to: md, atomically: true, encoding: .utf8)
        var draft = try #require(NoteDraft.load(from: package))
        try "Changed".write(to: md, atomically: true, encoding: .utf8)
        draft = try draft.reloadingMarkdown()
        #expect(draft.markdown == "Changed")
        try #require(draft.tasks.count == 3 && draft.closes.count == 1)
        draft.tasks[2].keep = false
        draft.closes[0].close = true
        let tasks = draft.tasksToAdd(afterSaving: settings.notesFolder.appendingPathComponent("Demo.md"),
                                     settings: settings, existing: [BoardTask(title: "Already open")])
        #expect(tasks.map(\.title) == ["Send report"])
        #expect(tasks.first?.assignees == ["Host"])
        #expect(draft.closes(onBoard: "first").count == 1)
        #expect(draft.closes(onBoard: "second").isEmpty)
        try Data().write(to: md)
        #expect(throws: (any Error).self) { try draft.reloadingMarkdown() }
    }

    @Test func retryThenSkipOnlyTheNote() async throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let package = try space.meeting()
        let tools = try ExampleTools(root: space.root, failures: [(1, "Error: no audio")])
        let host = ExampleHost(space.folders())
        let workflow = RecordingWorkflow(processing: Processing(tools: tools, log: { _ in }),
                                         secret: ExampleSecret(), notifications: host)
        workflow.enqueue(package.folder, .transcribe, in: host)
        try await host.waitForQueue()
        #expect(host.jobs.job(for: package.folder)?.failure?.contains("no audio") == true)
        workflow.enqueue(package.folder, .transcribe, in: host)
        workflow.skipNote(package.folder, in: host)
        try await host.waitForQueue()
        #expect(host.events == ["Transcript failed", "failed", "transcript", "Transcript ready"])
        #expect(host.jobs.job(for: package.folder) == nil)
        #expect(await tools.calls.map(\.tool) == ["engine", "engine"])
    }

    @Test func fallbackAndExplicitKeyAreScopedToTheRightTool() async throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let tools = try ExampleTools(root: space.root, failures: [(1, "not logged in")])
        let processing = Processing(tools: tools, log: { _ in })
        let answer = try await processing.ask("test", secret: ExampleSecret(), assistant: nil)
        #expect(answer == "fallback")
        #expect(processing.assistant(for: nil) == .codex)
        _ = try await processing.ask("test", secret: ExampleSecret(), assistant: "api")
        let evidence = try await processing.boardEvidence(from: "2026-01-03", to: "2026-01-04")
        #expect(evidence == "line1\nline2")
        let calls = await tools.calls
        #expect(calls.map(\.tool) == ["claude", "codex", "claude", "python"])
        #expect(calls.map(\.key) == [nil, nil, "sample", nil])
        #expect(calls.first(where: { $0.tool == "codex" })?.arguments.contains("read-only") == true)
    }

    @Test func timeoutDoesNotSwitchAssistantAndUnknownModelRetriesOnlyOnce() async throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let tools = try ExampleTools(root: space.root, failures: [(15, "timeout"), (1, "unknown model")])
        let processing = Processing(tools: tools, log: { _ in })
        await #expect(throws: ProcessingError.self) {
            _ = try await processing.ask("test", secret: ExampleSecret(), assistant: nil)
        }
        let answer = try await processing.ask("test", secret: ExampleSecret(), assistant: "claude")
        #expect(answer == "reply")
        let calls = await tools.calls
        #expect(calls.map(\.tool) == ["claude", "claude", "claude"])
        #expect(calls.map { $0.arguments.contains("--model") } == [true, true, false])
    }
}
