import AppKit
import ApplicationCore
import EngineCore
import EngineMac

/// Only desktop recordings can be reviewed here. The configured notes destination
/// is shared, but draft decisions and recent destinations belong to this preview.
@MainActor private final class DesktopReview: RecordingWorkspace, NotificationService {
    static let shared = DesktopReview()
    var callback: Callback?
    var jobs = RecordingJobs()
    var drafts: [PendingDraft] = []
    private var active: CurrentRecording? {
        CurrentRecording.load(from: DesktopMeetings.root.appendingPathComponent(".current.json"))
    }
    var isRecording: Bool { active != nil }
    private(set) var settings = Settings.defaults
    private var command: ClaudeCommand = .invalidProfile
    private var provider = ""
    private var routing = Set<URL>()
    private let people = DesktopPeople()
    private var processing = Processing(tools: MacTools(), log: { _ in })
    private let secret = KeychainSecret(service: "it.frabatx.notchscribe.anthropic", account: "api-key",
                                        label: "notchscribe — Anthropic API key")
    private lazy var worker = RecordingWorkflow(processing: processing, secret: secret, notifications: self, mode: .review)

    private init() { reload() }

    private func reload() {
        let config = DesktopConfiguration.load()
        let launcher = MacTools(desktop: config.launcher).claudeCommand
        command = launcher
        processing = Processing(tools: MacTools(pinnedCommand: command, desktop: config.launcher), log: { _ in })
        worker = RecordingWorkflow(processing: processing, secret: secret, notifications: self, mode: .review)
        var preferences = Settings.defaults
        if let data = try? Data(contentsOf: UserFolders.current.settings),
           let values = try? JSONDecoder().decode(Settings.self, from: data) {
            preferences = values
        }
        preferences.noteLanguage = NoteLanguage.load().rawValue
        config.apply(to: &preferences)
        if launcher.usesProfile { preferences.assistant = Assistant.claude.rawValue }
        settings = preferences
        let choice = preferences.assistant.flatMap(Assistant.init(rawValue:))
        provider = config.launcher?.name ?? (choice == .claude ? launcher.title : choice?.name ?? "Automatic")
    }

    private func send(_ state: String, _ folder: URL, _ message: String = "") {
        let event = ["state": state, "folder": folder.path, "message": message]
        guard let data = try? JSONEncoder().encode(event) else { return }
        data.withUnsafeBytes { callback?(0, 0, $0.baseAddress, Int32($0.count)) }
    }

    private func valid(_ folder: URL) -> Bool {
        guard folder.deletingLastPathComponent().standardizedFileURL.path == DesktopMeetings.root.standardizedFileURL.path,
              (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
              active?.folder != folder.path, MeetingPackage.isPackage(folder) else { return false }
        let files = ["meeting.json", "engine.json", "mic.m4a", "call.m4a", "frames", "frames.jsonl", "transcript.md",
                     "punti.md", "markers.jsonl", "nota-bozza.md", "nota-bozza.json", "note.md", "desktop-note.json", "nota-esito.json"]
        return !files.contains { file in
            (try? FileManager.default.destinationOfSymbolicLink(atPath: folder.appendingPathComponent(file).path)) != nil
        }
    }

    func handle(_ action: String, path: String, text: String) {
        if action == "reloadSettings" {
            reload()
            send("provider", DesktopMeetings.root, provider)
            return
        }
        if action == "quickTask" || action == "checkTasks" {
            Task {
                let root = DesktopMeetings.root
                do {
                    guard !CommandLine.arguments.contains("--test-record"), !command.usesProfile || command.executable != nil else {
                        throw ProjectIssue("Check the configured assistant and restart Notchscribe Desktop.")
                    }
                    if action == "checkTasks" {
                        let folders = try FileManager.default.contentsOfDirectory(at: root,
                            includingPropertiesForKeys: nil, options: .skipsHiddenFiles).filter(valid)
                        let proposals = try await processing.checkDesktopBoard(folders, settings: settings, secret: secret)
                        sendValue("boardChecked", root, proposals)
                    } else {
                        sendValue("taskPrepared", root, try await processing.prepareTask(text, settings: settings, secret: secret))
                    }
                } catch {
                    send("taskFailed", root, (error as? ProjectIssue)?.errorDescription ?? "Assistant unavailable. Edit the task manually.")
                }
            }
            return
        }
        if action.hasPrefix("people") {
            people.handle(action, path: path, text: text, processing: processing, valid: { url in
                guard self.valid(url), !self.routing.contains(url) else { return false }
                if let job = self.jobs.job(for: url) { return job.failure != nil }
                return true
            }, send: send)
            return
        }
        if action == "list" {
            let folders = (try? FileManager.default.contentsOfDirectory(at: DesktopMeetings.root,
                includingPropertiesForKeys: [.isSymbolicLinkKey], options: .skipsHiddenFiles)) ?? []
            send("provider", DesktopMeetings.root, provider)
            for url in folders.sorted(by: { $0.path > $1.path }).lazy.filter({ self.valid($0) }).prefix(30) {
                send("meeting", url)
            }
            return
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        guard valid(folder) else { return send("missing", folder, "This recording is unavailable.") }
        if action == "reveal" { NSWorkspace.shared.open(folder); return }
        let package = MeetingPackage(folder: folder)
        let transcript = folder.appendingPathComponent("transcript.md")
        let approved = folder.appendingPathComponent("note.md")
        if action == "revealNote" {
            let location = ReviewReceipt.load(package)?.location ?? approved.path
            if location.hasPrefix("/"), (location as NSString).pathExtension.lowercased() == "md" {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: location)])
            } else if let url = URL(string: location), url.scheme == "https",
                      let host = url.host, host == "notion.so" || host == "www.notion.so" {
                NSWorkspace.shared.open(url)
            }
            return
        }
        let files = FileManager.default
        if let job = jobs.job(for: folder), job.failure == nil {
            return send(job.kind == .draft ? "writing" : "transcribing", folder)
        }
        if let receipt = ReviewReceipt.load(package) {
            sendValue("published", folder, receipt)
            return
        }
        if files.fileExists(atPath: approved.path) {
            if action == "approve" {
                return send("saveFailed", folder, "A note.md already exists. Your edits are still here.")
            }
            guard let note = try? String(contentsOf: approved, encoding: .utf8) else {
                return send("missing", folder, "Could not read the saved note.")
            }
            return send("approved", folder, note)
        }
        if NoteDraft.hasDecision(in: package) || files.fileExists(atPath: folder.appendingPathComponent("desktop-note.json").path) {
            return send("missing", folder, "This draft was already reviewed. Check its recording folder.")
        }
        if ["routes", "suggest", "plan", "approve", "tasks"].contains(action) {
            guard routing.insert(folder).inserted else { return }
            Task {
                defer { routing.remove(folder) }
                await route(action, package: package, text: text)
            }
        } else if let draft = NoteDraft.load(from: package) {
            send("draft", folder, draft.markdown)
        } else if ["nota-bozza.md", "nota-bozza.json"].contains(where: {
            files.fileExists(atPath: folder.appendingPathComponent($0).path)
        }) {
            send("missing", folder, "An incomplete draft already exists. Check the recording folder.")
        } else if !files.fileExists(atPath: transcript.path) {
            guard action == "transcribe" else { return send("waiting", folder) }
            guard MacTools().bundledEngineFolder != nil else {
                return send("transcriptFailed", folder, "The transcription engine is missing. Rebuild the desktop app.")
            }
            send("transcribing", folder)
            worker.enqueue(folder, .transcribe, in: self)
        } else if action == "draft" {
            guard !CommandLine.arguments.contains("--test-record") else {
                return send("draftFailed", folder, "Assistant disabled in capture tests.")
            }
            guard !command.usesProfile || command.executable != nil else {
                return send("draftFailed", folder, "Check the configured assistant profile and restart Notchscribe Desktop.")
            }
            send("writing", folder)
            worker.enqueue(folder, .draft, in: self)
        } else {
            transcriptReady(in: folder, lines: TranscriptLine.reviewLines(from: package))
        }
    }

    private func sendValue(_ state: String, _ folder: URL, _ value: some Encodable) {
        guard let data = try? JSONEncoder().encode(value) else {
            return send("routeFailed", folder, "Could not read the destination.")
        }
        send(state, folder, String(decoding: data, as: UTF8.self))
    }

    private func route(_ action: String, package: MeetingPackage, text: String) async {
        let folder = package.folder
        do {
            guard valid(folder), NoteDraft.load(from: package) != nil,
                  !CommandLine.arguments.contains("--test-record") else {
                throw ProjectIssue("Note routing requires a saved draft outside capture tests.")
            }
            let input = try JSONDecoder().decode(ReviewChoice.self, from: Data(text.utf8))
            let history = UserFolders.current.support.deletingLastPathComponent()
                .appendingPathComponent("Notchscribe Desktop/review.json")
            var notion: NotionClient?
            if input.usesNotion, action != "tasks", settings.notionDataSource != nil {
                let key = KeychainSecret(service: "it.frabatx.notchscribe.notion", account: "integration",
                                         label: "notchscribe — Notion integration")
                if let token = key.read() { notion = NotionClient(token: token) }
            }
            let routes = ReviewRoutes(settings: settings, historyURL: history, client: notion)
            switch action {
            case "approve":
                sendValue("published", folder, try await routes.approve(in: package, choice: input))
            case "plan":
                send("planned", folder, try await routes.plan(input))
            case "tasks":
                guard !command.usesProfile || command.executable != nil else {
                    throw ProjectIssue("Check the configured assistant profile and restart Notchscribe Desktop.")
                }
                sendValue("taskChoices", folder, try await processing.reviewTasks(input, settings: settings, secret: secret))
            case "suggest":
                guard !command.usesProfile || command.executable != nil else {
                    throw ProjectIssue("Check the configured assistant profile and restart Notchscribe Desktop.")
                }
                let catalog = try await routes.catalog(for: package, choice: input)
                let value = try await processing.suggestRoute(input, catalog: catalog, settings: settings, secret: secret)
                sendValue("suggested", folder, value)
            default:
                sendValue("routes", folder, try await routes.catalog(for: package, choice: input))
            }
        } catch {
            let message = (error as? ProjectIssue)?.errorDescription ?? (error as? NotionError)?.errorDescription
            let fallback = action == "suggest" ? "Could not get a suggestion. You can still choose manually." :
                "Check the destination and permissions. Your edits are still here."
            send(action == "approve" ? "saveFailed" : "routeFailed", folder, message ?? fallback)
        }
    }

    func transcriptReady(in folder: URL, lines: [TranscriptLine]) {
        send(lines.isEmpty ? "empty" : "ready", folder)
    }

    func draftReady(in folder: URL) {
        handle("load", path: folder.path, text: "")
    }

    func jobFailed(_ job: RecordingJob, title: String, message: String) {
        if job.kind == .draft {
            send("draftFailed", job.folder, "Check the assistant, its sign-in and connection, then try again.")
        } else {
            send("transcriptFailed", job.folder, "Check the audio and model download, then retry.")
        }
    }

    func noteContext(for package: MeetingPackage, info: MeetingInfo) -> Processing.NoteContext {
        .local(package, settings: settings)
    }

    // Completion is presented inline even when the panel has been hidden.
    func setUp(onOpen: @escaping (URL) -> Void) {}
    func post(title: String, body: String, folder: URL) {}
}

@_cdecl("studio_review")
@MainActor public func studioReview(
    _ callback: @escaping @convention(c) (Int32, Int32, UnsafeRawPointer?, Int32) -> Void,
    _ action: UnsafePointer<CChar>, _ path: UnsafePointer<CChar>, _ text: UnsafePointer<CChar>
) {
    let review = DesktopReview.shared
    review.callback = callback
    review.handle(String(cString: action), path: String(cString: path), text: String(cString: text))
}
