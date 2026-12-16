import AppKit
import ApplicationCore
import EngineCore
import EngineMac
import SwiftUI

/// The guide: notchscribe set up one step at a time, each with a check mark that turns green by itself when the
/// thing really works (a permission given, an assistant logged in, the skills installed). It opens by itself on a
/// new installation; again from the icon's menu ("Setup guide…"), and one step at a time from the settings
/// ("Guide me"). Every step can be skipped, and nothing is written without the user's ok.
enum GuideStep: String, CaseIterable, Identifiable {
    case welcome, permissions, assistant, skills, notes, board, trial, done

    var id: String { rawValue }

    /// The whole guide, in order
    static var full: [GuideStep] { allCases }

    var title: String {
        switch self {
        case .welcome: "Welcome"
        case .permissions: "Permissions"
        case .assistant: "Assistant"
        case .skills: "Skills & connections"
        case .notes: "Where notes go"
        case .board: "Board"
        case .trial: "Try it"
        case .done: "Done"
        }
    }

    var symbol: String {
        switch self {
        case .welcome: "hand.wave"
        case .permissions: "lock.shield"
        case .assistant: "sparkles"
        case .skills: "puzzlepiece.extension"
        case .notes: "doc.text"
        case .board: "checklist"
        case .trial: "play.circle"
        case .done: "flag.checkered"
        }
    }

    /// Why the step is there, in one or two lines
    var why: String {
        switch self {
        case .welcome: "notchscribe records your calls, transcribes them on this Mac, prepares their note and tasks, and "
            + "puts them where you want. A few minutes to set it up, one step at a time."
        case .permissions: "macOS asks your permission for the microphone, for recording the call and for notifications. "
            + "The check mark turns green by itself when you allow it."
        case .assistant: "The note is written by an assistant: Claude (with the subscription or an API key) or Codex. "
            + "Here you see whether it is installed and signed in, and what to do if not."
        case .skills: "To work with your calls in your own Claude Code or Codex sessions too: the skills, the "
            + "notchscribe-engine command and the connection to the call in progress."
        case .notes: "Where to save your call notes: an Obsidian vault, a Markdown folder or a Notion database."
        case .board: "The tasks taken in calls end up on a board, which you see in the panel and in the widget."
        case .trial: "An example call, inside the app: the assistant writes its note, you review it and save it where "
            + "you chose. This way you see the whole round before your first real call."
        case .done: "Here is what is ready. Whatever you skipped is here whenever you want it."
        }
    }
}

// MARK: - The window

@MainActor
enum GuideWindow {
    private static var window: NSWindow?

    /// The guide, or only some of its steps ("Guide me" in a settings tab opens just that one).
    static func show(model: AppModel, steps: [GuideStep] = GuideStep.full, start: GuideStep? = nil) {
        window?.close()
        let created = make(model: model, steps: steps, start: start)
        created.center()
        window = created
        NSApp.activate()
        created.makeKeyAndOrderFront(nil)
    }

    /// The window, not shown yet (`--istantanea` draws it outside the screens).
    static func make(model: AppModel, steps: [GuideStep] = GuideStep.full, start: GuideStep? = nil) -> NSWindow {
        let whole = steps == GuideStep.full
        let host = NSHostingController(rootView: GuideView(
            model: model, steps: steps, start: start.flatMap { steps.firstIndex(of: $0) } ?? 0,
            close: { window?.close() }))
        host.sizingOptions = [.preferredContentSize]
        let created = NSWindow(contentViewController: host)
        created.title = whole ? "notchscribe setup guide" : "Guide: \(steps.first?.title ?? "")"
        created.styleMask = [.titled, .closable]
        created.isReleasedWhenClosed = false
        // Closed (with Finish or the red button): it does not open by itself any more
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: created, queue: .main) { _ in
            MainActor.assumeIsolated {
                if whole || model.settings.guideSeen != true {
                    model.change {
                        $0.guideSeen = true
                        $0.guideStep = nil
                    }
                }
            }
        }
        return created
    }
}

// MARK: - The live checks

/// What each step checks, read again while the guide is open: permissions every two seconds, the assistants and the
/// skills when the window comes back in front (after the Terminal) or on "Check again".
@MainActor
final class GuideChecks: ObservableObject {
    let preview: Bool
    let permissions: any PermissionService
    let processing: Processing
    @Published var microphone: PermissionState
    @Published var screen: Bool
    @Published var notifications: PermissionState?
    @Published var claude: Processing.ToolState?
    @Published var codex: Processing.ToolState?
    @Published var skills: [SkillPackage.Tool: SkillPackage.State] = [:]
    @Published var command = SkillPackage.command
    @Published var servers: [SkillPackage.Tool: Bool?] = [:]
    @Published var checkingTools = false

    init(permissions: any PermissionService, processing: Processing, preview: Bool) {
        self.preview = preview
        self.processing = processing
        self.permissions = permissions
        microphone = preview ? .notDetermined : permissions.microphone
        screen = !preview && permissions.screen
        // A public screenshot must never show the local assistant account or start a tool to check it.
        if preview {
            notifications = .notDetermined
            claude = .ready("")
            codex = .loggedOut
            skills = [.claude: .notInstalled, .codex: .notInstalled]
            servers = [.claude: false, .codex: false]
        }
    }

    func refreshPermissions() async {
        microphone = permissions.microphone
        screen = permissions.screen
        notifications = await permissions.notifications()
    }

    func refreshTools() async {
        guard !preview, !checkingTools else { return }
        checkingTools = true
        let started = Date()
        defer { AppLog.write(String(format: "guide: assistants and skills checked in %.1f s", Date().timeIntervalSince(started))) }
        async let claudeNow = processing.claudeState()
        async let codexNow = processing.codexState()
        async let claudeSkills = SkillPackage.state(of: .claude)
        async let codexSkills = SkillPackage.state(of: .codex)
        async let claudeServer = SkillPackage.callServer(in: .claude)
        async let codexServer = SkillPackage.callServer(in: .codex)
        claude = await claudeNow
        codex = await codexNow
        skills = [.claude: await claudeSkills, .codex: await codexSkills]
        servers = [.claude: await claudeServer, .codex: await codexServer]
        command = SkillPackage.command
        checkingTools = false
    }

    /// Whether a step is done: true (green), false (to do), nil (not known yet, or nothing to check).
    func isDone(_ step: GuideStep, model: AppModel) -> Bool? {
        let settings = model.settings
        switch step {
        case .welcome:
            return !settings.recorderName.trimmingCharacters(in: .whitespaces).isEmpty
        case .permissions:
            return microphone == .authorized && screen
        case .assistant:
            switch settings.assistant {
            case Assistant.claudeAPI.rawValue:
                // The key is used through the claude command: both are needed (signed in or not)
                guard !processing.claudeCommand.usesProfile, model.services.anthropic.exists else { return false }
                return claude.map { $0 != .missing }
            case Assistant.codex.rawValue: return codex.map(\.isReady)
            case Assistant.claude.rawValue: return claude.map(\.isReady)
            default:
                guard let claude else { return nil }
                return claude.isReady || codex?.isReady == true
            }
        case .skills:
            let tools = SkillPackage.Tool.allCases.filter { skills[$0] != nil && skills[$0] != .noTool }
            // No assistant installed: nothing to install the skills in, so not done
            guard !tools.isEmpty else { return skills.isEmpty ? nil : false }
            // Installed, turned on and not older than the copy inside the app
            return tools.contains { SkillPackage.isReady(skills[$0]) }
        case .notes:
            switch settings.destination {
            case .notion: return model.services.notion.exists && settings.notionDataSource != nil
            default: return isFolder(settings.vaultFolder)
            }
        case .board:
            return isFolder(settings.boardFolder.path)
        case .trial:
            return settings.exampleDone == true
        case .done:
            return nil
        }
    }

    private func isFolder(_ path: String) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
    }
}

// MARK: - The guide's view

struct GuideView: View {
    @ObservedObject var model: AppModel
    @StateObject private var checks: GuideChecks
    let steps: [GuideStep]
    @State var index: Int
    let close: () -> Void

    init(model: AppModel, steps: [GuideStep], start: Int = 0, close: @escaping () -> Void) {
        self.model = model
        _checks = StateObject(wrappedValue: GuideChecks(
            permissions: model.services.permissions, processing: model.services.processing, preview: model.offline))
        self.steps = steps
        _index = State(initialValue: min(start, max(steps.count - 1, 0)))
        self.close = close
    }

    private var step: GuideStep { steps[index] }
    private var single: Bool { steps.count == 1 }

    var body: some View {
        HStack(spacing: 0) {
            if !single {
                sidebar
                Divider()
            }
            VStack(alignment: .leading, spacing: 0) {
                header
                content
                Divider()
                footer
            }
        }
        .frame(width: single ? 640 : 820, height: 600)
        .task { await checks.refreshTools() }
        .task {
            guard !checks.preview else { return }
            while !Task.isCancelled {
                await checks.refreshPermissions()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        // Back from the Terminal or the system settings: read again what may have changed there
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            Task { await checks.refreshTools() }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(steps.enumerated()), id: \.element) { offset, item in
                Button { index = offset } label: {
                    HStack(spacing: 8) {
                        mark(item)
                        Text(item.title).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 7).fill(offset == index ? Color.accentColor.opacity(0.18) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Text("You can run the guide again anytime: icon menu › Setup guide…")
                .font(.caption).foregroundStyle(.secondary).padding(10)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 8)
        .frame(width: 200)
        .background(Color.primary.opacity(0.03))
    }

    @ViewBuilder private func mark(_ item: GuideStep) -> some View {
        switch checks.isDone(item, model: model) {
        case true?: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case false?: Image(systemName: "circle").foregroundStyle(.secondary)
        case nil: Image(systemName: item.symbol).foregroundStyle(.secondary)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: step.symbol).font(.title2).foregroundStyle(.tint)
                Text(step.title).font(.title2.bold())
                Spacer()
                if checks.isDone(step, model: model) == true {
                    Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.callout.bold())
                }
            }
            Text(step.why).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 4)
    }

    @ViewBuilder private var content: some View {
        Group {
            switch step {
            case .welcome: WelcomeStep(model: model)
            case .permissions: PermissionsStep(model: model, checks: checks)
            case .assistant: AssistantStep(model: model, checks: checks)
            case .skills: SkillsStep(checks: checks)
            case .notes: NotesStep(model: model)
            case .board: BoardStep(model: model)
            case .trial: TrialStep(model: model)
            case .done: DoneStep(model: model, checks: checks, steps: steps)
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack {
            if !single && index > 0 {
                Button("Back") { index -= 1 }
            }
            Spacer()
            if single {
                Button("Close") { close() }.keyboardShortcut(.defaultAction)
            } else if step == .done {
                Button("Finish") {
                    // The trial's example goes away with the guide: nothing of it is left
                    if !model.exampleFolders.isEmpty { model.removeExample(ask: false) }
                    close()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.savingNote)
            } else if checks.isDone(step, model: model) == true {
                Button("Next") { index += 1 }.keyboardShortcut(.defaultAction)
            } else {
                Text("You can come back to it anytime").font(.caption).foregroundStyle(.secondary)
                Button("Skip for now") { index += 1 }
                Button("Next") { index += 1 }.keyboardShortcut(.defaultAction).disabled(checks.isDone(step, model: model) == false)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

// MARK: - Steps

/// A row of a step: what, its state (green when done) and what to do.
private struct CheckRow<Actions: View>: View {
    let title: String
    let detail: String
    let done: Bool?
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: done == true ? "checkmark.circle.fill" : done == false ? "circle" : "questionmark.circle")
                .foregroundStyle(done == true ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) { actions() }
        }
        .padding(.vertical, 2)
    }
}

/// A command to type in the Terminal, with "Copy".
private struct CommandBox: View {
    let command: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            Text(command).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.07)))
            Button(copied ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copied = true
            }
        }
    }
}

private func openTerminal() {
    if let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
        NSWorkspace.shared.openApplication(at: terminal, configuration: NSWorkspace.OpenConfiguration())
    }
}

private func openSystemSettings(_ pane: String) {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
}

private struct WelcomeStep: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                Label("Records the call (Teams, Meet, Zoom, Slack…) or the screen, with your microphone on its own track.", systemImage: "record.circle")
                Label("Transcribes it on this Mac and recognizes who is speaking: the audio goes nowhere.", systemImage: "waveform")
                Label("An assistant writes its note and proposes the tasks: you approve them before they are saved.", systemImage: "doc.text")
            }
            Section("Who you are") {
                TextField("Your name", text: setting(model, \.recorderName), prompt: Text("First and last name"))
                Note("Used to recognize your voice on the microphone and to know which tasks are yours.")
            }
        }
    }
}

private struct PermissionsStep: View {
    @ObservedObject var model: AppModel
    @ObservedObject var checks: GuideChecks

    var body: some View {
        Form {
            Section {
                CheckRow(
                    title: "Microphone", detail: "To record your voice, on a track separate from the call's.",
                    done: checks.microphone == .authorized
                ) {
                    switch checks.microphone {
                    case .authorized: EmptyView()
                    case .notDetermined:
                        Button("Allow") { Task { await checks.permissions.requestMicrophone(); await checks.refreshPermissions() } }
                    default: Button("Open System Settings") { openSystemSettings("Privacy_Microphone") }
                    }
                }
                CheckRow(
                    title: "Screen and audio recording",
                    detail: "To record the call's audio (the others' voices) and the slides shown. After you allow it, "
                        + "macOS wants the app to reopen.",
                    done: checks.screen
                ) {
                    if !checks.screen {
                        Button("Allow") { checks.permissions.requestScreen() }
                        Button("Open System Settings") { openSystemSettings("Privacy_ScreenCapture") }
                        Button("Reopen notchscribe") { model.relaunch(guideAt: .permissions) }
                            .disabled(model.isRecording)
                    }
                }
                CheckRow(
                    title: "Notifications", detail: "To tell you when a note is ready to review. Optional.",
                    done: checks.notifications.map { $0 == .authorized }
                ) {
                    switch checks.notifications {
                    case .notDetermined?:
                        Button("Allow") {
                            Task {
                                await checks.permissions.requestNotifications()
                                await checks.refreshPermissions()
                            }
                        }
                    case .denied?:
                        Button("Open System Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    default: EmptyView()
                    }
                }
            }
            Section {
                Note("If notchscribe already shows in System Settings but the check mark stays grey, turn its switch off and "
                    + "on again, then “Reopen notchscribe”.")
            }
        }
    }
}

private struct AssistantStep: View {
    @ObservedObject var model: AppModel
    @ObservedObject var checks: GuideChecks

    private var choice: String { model.settings.assistant ?? "auto" }
    private var command: ClaudeCommand { checks.processing.claudeCommand }

    var body: some View {
        Form {
            Section("Who writes the note") {
                Picker("Assistant", selection: Binding(
                    get: { choice }, set: { model.chooseAssistant($0 == "auto" ? nil : $0) }
                )) {
                    Text("Automatic: Claude, then Codex if Claude does not work").tag("auto")
                    Text("Claude with the subscription (Pro, Max, Team…)").tag(Assistant.claude.rawValue)
                    Text("Claude with an API key: pay per use").tag(Assistant.claudeAPI.rawValue)
                        .disabled(command.usesProfile)
                    Text("Codex, with the ChatGPT account").tag(Assistant.codex.rawValue)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }
            if choice != Assistant.codex.rawValue && choice != Assistant.claudeAPI.rawValue {
                Section("Claude Code") { claude }
            }
            if choice == Assistant.claudeAPI.rawValue && command.usesProfile {
                Note("The configured Claude profile uses its own sign-in. Choose the subscription or Codex.")
            } else if choice == Assistant.claudeAPI.rawValue {
                Section("Anthropic API key") {
                    CheckRow(
                        title: model.services.anthropic.exists ? "Key in the Keychain" : "No key",
                        detail: "You create it at console.anthropic.com, under API Keys. Claude Code must be installed too "
                            + "(below): it writes the note, paying with the key.",
                        done: model.services.anthropic.exists
                    ) {
                        Button(model.services.anthropic.exists ? "Change…" : "Enter…") { model.enterAPIKey() }
                    }
                    if checks.claude == .missing { claudeInstall }
                }
            }
            if choice == Assistant.codex.rawValue || choice == "auto" {
                Section(choice == "auto" ? "Codex (backup, optional)" : "Codex") { codex }
            }
            Section {
                HStack {
                    Button("Check again") { Task { await checks.refreshTools() } }
                    if checks.checkingTools { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Open Terminal") { openTerminal() }
                }
            }
        }
    }

    @ViewBuilder private var claude: some View {
        CheckRow(
            title: command.title, detail: checks.claude.map(checks.processing.claudeDescription) ?? "checking…",
            done: checks.claude.map(\.isReady)
        ) { EmptyView() }
        switch checks.claude {
        case .missing?:
            if !command.usesProfile { claudeInstall }
        case .loggedOut?:
            if let login = command.login {
                if command.usesProfile {
                    Note("Run this command in Terminal and complete sign-in in your browser.")
                } else {
                    Note("Open Terminal, type this command and then /login, and follow the browser.")
                }
                CommandBox(command: login)
            }
        default: EmptyView()
        }
    }

    @ViewBuilder private var claudeInstall: some View {
        Note("To install it, open Terminal and paste this command (from Claude Code's official guide); then come back here.")
        CommandBox(command: "curl -fsSL https://claude.ai/install.sh | bash")
        Link("Official installation guide", destination: URL(string: "https://code.claude.com/docs/en/setup")!)
            .font(.callout)
    }

    @ViewBuilder private var codex: some View {
        CheckRow(
            title: "Codex", detail: checks.codex?.description(login: "codex login") ?? "checking…",
            done: checks.codex.map(\.isReady)
        ) { EmptyView() }
        switch checks.codex {
        case .missing?:
            Note("To install it you need Node.js; then in Terminal:")
            CommandBox(command: "npm install -g @openai/codex")
        case .loggedOut?:
            Note("Connect it to your ChatGPT account:")
            CommandBox(command: "codex login")
        default: EmptyView()
        }
    }
}

private struct SkillsStep: View {
    @ObservedObject var checks: GuideChecks
    @State private var working: String?
    @State private var problem: String?

    var body: some View {
        Form {
            SkillInstallSection(preview: checks.preview ? checks.skills : nil) { Task { await checks.refreshTools() } }
            Section("Command and call in progress") {
                CheckRow(
                    title: "notchscribe-engine command",
                    detail: commandDetail, done: { if case .ready = checks.command { true } else { false } }()
                ) {
                    if checks.command == .missing {
                        Button("Install") { work("command") { try SkillPackage.installCommand() } }
                    }
                }
                ForEach(SkillPackage.Tool.allCases, id: \.self) { tool in
                    if checks.skills[tool] != .noTool {
                        CheckRow(
                            title: "Call in progress in \(tool.name)",
                            detail: "During a call you can ask the assistant what was said or what is on screen (MCP).",
                            done: checks.servers[tool] ?? nil
                        ) {
                            if working == tool.name {
                                ProgressView().controlSize(.small)
                            } else if checks.servers[tool] == false {
                                Button("Connect") { work(tool.name) { try await SkillPackage.addCallServer(to: tool) } }
                            }
                        }
                    }
                }
                if let problem {
                    Text(problem).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                Note("All optional: the app does not need them to write the notes. Sessions already open see the changes "
                    + "after they restart.")
            }
        }
    }

    private var commandDetail: String {
        switch checks.command {
        case .ready(let target): "Installed, in ~/.local/bin (it points to \((target as NSString).abbreviatingWithTildeInPath))."
        case .missing: "The skills use it to read the settings, the tasks and the calls: it goes in ~/.local/bin."
        case .blocked: "There is already a file with this name in ~/.local/bin that is not the engine: it is left as it is."
        }
    }

    private func work(_ what: String, _ action: @escaping () async throws -> Void) {
        working = what
        problem = nil
        Task {
            do { try await action() } catch { problem = error.localizedDescription }
            await checks.refreshTools()
            working = nil
        }
    }
}

/// Where the notes go: the vaults Obsidian knows, a plain folder, or Notion built with one click.
private struct NotesStep: View {
    @ObservedObject var model: AppModel
    @State private var vaults = ObsidianVault.all()
    @State private var page = ""
    @State private var building = false
    @State private var problem: String?

    private var destination: NoteDestination { model.settings.destination }
    private var notion: NotionState { model.notion }

    var body: some View {
        Form {
            Section {
                Picker("Notes go to", selection: Binding(get: { destination }, set: { model.chooseDestination($0) })) {
                    ForEach(NoteDestination.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            switch destination {
            case .obsidian: obsidian
            case .folder: folder
            case .notion: notionSteps
            }
            Section("Already have calls elsewhere?") {
                HStack {
                    Note("You bring the ones in Obsidian, in a folder or on Notion from Settings › Notes, “Bring in your "
                        + "existing calls”: always as a copy, with transcripts and pictures.")
                    Spacer()
                    Button("Open") { SettingsWindow.show(model: model, tab: .notes) }
                }
            }
        }
        .onAppear { if destination == .notion { model.refreshNotion() } }
    }

    // MARK: Obsidian

    @ViewBuilder private var obsidian: some View {
        Section("Your vault") {
            if vaults.isEmpty {
                Note("No Obsidian vault found on this Mac. If you use Obsidian, open the vault in it once, or choose it "
                    + "below; if you don't, choose “\(NoteDestination.folder.name)”.")
            }
            ForEach(vaults, id: \.path) { vault in
                Button { model.change { $0.vaultFolder = vault.path } } label: {
                    HStack(spacing: 10) {
                        Image(systemName: vault.path == model.settings.vaultFolder ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(vault.name)
                            Text((vault.path as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if vault.open { Text("open in Obsidian").font(.caption).foregroundStyle(.secondary) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            FolderRow(title: vaults.isEmpty ? "Vault folder" : "Another folder", path: model.settings.vaultFolder) {
                model.chooseNotesFolder()
            }
        }
        organization
    }

    // MARK: Plain folder

    @ViewBuilder private var folder: some View {
        Section("The folder") {
            FolderRow(title: "Notes folder", path: model.settings.vaultFolder) { model.chooseNotesFolder() }
            Note("Plain Markdown, which opens in any editor (Typora, VS Code, iA Writer, GitHub): links and "
                + "pictures with paths relative to the note.")
        }
        organization
    }

    private var organization: some View {
        Section("How it is organized") {
            Note("With the project map (a note “\(ProjectMap.noteName)” in the folder) each project's note goes in its "
                + "folder; without it, in the folder for notes without a project. Transcripts go in "
                + "“00_Transcriptions”, pictures in one subfolder per project.")
            TextField("Notes without a project", text: text(model, \.inboxFolder), prompt: Text(model.settings.noteInbox))
            TextField("Pictures", text: text(model, \.attachmentsFolder), prompt: Text(model.settings.noteAttachments))
        }
    }

    // MARK: Notion

    @ViewBuilder private var notionSteps: some View {
        Section("1. Create the integration") {
            CheckRow(
                title: "An internal integration on Notion",
                detail: "At notion.so/profile/integrations: “New integration”, type Internal, name “notchscribe”, your "
                    + "workspace. Under Capabilities keep reading, updating and inserting content, then Save. Finally "
                    + "“Show” and copy the Internal Integration Secret.",
                done: model.services.notion.exists
            ) {
                Link("Open Notion", destination: URL(string: "https://www.notion.so/profile/integrations")!)
            }
        }
        Section("2. Paste the secret") {
            CheckRow(
                title: notion.account ?? (model.services.notion.exists ? "Secret saved, to be checked" : "Not connected yet"),
                detail: "It stays in the Mac's Keychain, not in the settings file.",
                done: notion.account != nil
            ) {
                if notion.checking { ProgressView().controlSize(.small) }
                Button(model.services.notion.exists ? "Change…" : "Paste…") { model.connectNotion() }
            }
            if let problem = notion.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
            }
        }
        Section("3. Give access to a page") {
            CheckRow(
                title: notion.pages.isEmpty ? "No shared pages" : "The integration sees \(notion.pages.count == 1 ? "1 page" : "\(notion.pages.count) pages")",
                detail: "In Notion create an empty page, for example “notchscribe”. Open it, menu ••• › Connections, search "
                    + "for your integration and confirm. Then “Check”.",
                done: notion.account == nil ? nil : !notion.pages.isEmpty || notion.structure != nil
            ) {
                Button("Check") { model.refreshNotion() }.disabled(notion.account == nil)
            }
        }
        Section("4. The structure") {
            if let structure = notion.structure {
                CheckRow(
                    title: "Found: Calls, Projects, People and Decisions",
                    detail: "The notes go in the Calls database; projects, people and decisions get linked by themselves.",
                    done: model.settings.notionDataSource == structure
                ) {
                    if model.settings.notionDataSource != structure {
                        Button("Use it") { run { try await model.buildNotionStructure(in: "") } }
                    }
                }
            } else {
                CheckRow(
                    title: "Build the structure",
                    detail: "Four linked databases in the page you choose: Calls (one page per call), Projects, People and "
                        + "Decisions, with counts that fill in by themselves. The rest of your Notion is not touched.",
                    done: notion.account == nil ? nil : false
                ) {
                    if building {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Build") { run { try await model.buildNotionStructure(in: page) } }
                            .disabled(page.isEmpty)
                    }
                }
                if !notion.pages.isEmpty {
                    Picker("In the page", selection: $page) {
                        Text("Choose…").tag("")
                        ForEach(notion.pages, id: \.id) { Text($0.title).tag($0.id) }
                    }
                }
            }
            if let problem {
                Text(problem).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
        if notion.account != nil && !notion.databases.isEmpty {
            Section("Or one of your databases") {
                Picker("Notes database", selection: Binding(
                    get: { model.settings.notionDataSource ?? "" },
                    set: { model.chooseNotionDatabase($0.isEmpty ? nil : $0) }
                )) {
                    Text("Choose…").tag("")
                    ForEach(notion.databases, id: \.id) { Text($0.name).tag($0.id) }
                }
                Note("With any database the app fills in the columns it finds by name (Date, Project, People…).")
            }
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        building = true
        problem = nil
        Task {
            do { try await work() } catch { problem = error.localizedDescription }
            building = false
        }
    }
}

private struct BoardStep: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("The board") {
                FolderRow(title: "Tasks folder", path: model.settings.boardFolder.path) {
                    if let path = chooseFolder(starting: model.settings.boardFolder.path, message: "Choose the tasks folder") {
                        model.change { $0.tasksFolder = path }
                    }
                }
                Note("One file per task, in Backlog.md format: the panel, the widget and the assistants read it "
                    + "(with the “tasks” skill). If the folder is not there, it is created with the first task.")
                Button("Open the board") { model.openBoard() }
                Note("Evening check is \(model.settings.checksBoard ? "on" : "off"). In Settings → Board you can choose "
                    + "whether to send open tasks, notes, documents, assistant sessions and commits to your assistant.")
            }
            Section("The widget") {
                Note("To see your tasks on the desktop: right-click the desktop › Edit Widgets…, search for "
                    + "“notchscribe” and drag in the size you want.")
            }
        }
    }
}

/// The example call: drafted, looked at, saved; then taken away.
private struct TrialStep: View {
    @ObservedObject var model: AppModel
    @State private var state = ExampleState.none
    @State private var problem: String?

    private var drafted: Bool {
        switch state {
        case .draft, .saved, .discarded: true
        default: false
        }
    }

    private var saved: Bool { if case .saved = state { true } else { false } }

    var body: some View {
        Form {
            Section {
                CheckRow(
                    title: "1. Prepare the example note",
                    detail: "Prepare asks your assistant to read a fictional transcript and slide using your account. "
                        + "No recording is needed. The draft stays on your Mac until you save it.",
                    done: drafted || saved
                ) {
                    switch state {
                    case .working:
                        ProgressView().controlSize(.small)
                        Text("writing…").foregroundStyle(.secondary)
                    case .none, .failed:
                        Button("Prepare") {
                            do { try model.startExample() } catch { problem = error.localizedDescription }
                            refresh()
                        }
                        .disabled(ExampleCall.bundled == nil)
                    default: EmptyView()
                    }
                }
                CheckRow(
                    title: "2. Review it and save it",
                    detail: "It opens in the panel under the icon: look at where it goes, the decisions and the proposed tasks, "
                        + "then press “\(model.settings.destination.saveTitle)”. For the example, the tasks do not go on the board.",
                    done: saved
                ) {
                    if state == .draft { Button("Open draft") { model.openExampleDraft() } }
                }
                CheckRow(
                    title: "3. Look at it where you saved it",
                    detail: "The note, its transcript and the slide, in your notes.",
                    done: saved
                ) {
                    if case .saved(let note?) = state { Button("Open the note") { model.openNote(note) } }
                }
                if case .failed(let why) = state {
                    Text("It did not work: \(why). Check the Assistant step and try again.")
                        .font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                if let problem {
                    Text(problem).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
            }
            if state != .none {
                Section {
                    HStack {
                        Note("With “Finish”, at the end of the guide, the example and everything it made are removed (to the "
                            + "Trash, recoverable). To remove it sooner:")
                        Spacer()
                        Button("Remove the example", role: .destructive) { model.removeExample(); refresh() }
                            .disabled(state == .working || model.savingNote)
                    }
                }
            }
        }
        .task {
            while !Task.isCancelled {
                refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func refresh() {
        let now = model.exampleState
        if now != state { state = now }
    }
}

private struct DoneStep: View {
    @ObservedObject var model: AppModel
    @ObservedObject var checks: GuideChecks
    let steps: [GuideStep]

    var body: some View {
        Form {
            Section("Where things stand") {
                ForEach(steps.filter { $0 != .done && $0 != .welcome }) { step in
                    let done = checks.isDone(step, model: model)
                    LabeledContent {
                        Text(done == true ? "ready" : done == false ? "to do" : "—")
                            .foregroundStyle(done == true ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                    } label: {
                        Label(step.title, systemImage: step.symbol)
                    }
                }
            }
            if !model.exampleFolders.isEmpty {
                Section {
                    Label("With “Finish” the trial's example and everything it made are removed: your notes stay clean.",
                          systemImage: "trash")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Section("To do it again") {
                Note("The whole guide: icon menu › Setup guide…. A single step: in Settings, every tab has its own "
                    + "“Guide me”.")
                Note("To record: ⌃⌥R, or the icon menu. The panel opens with ⌃⌥N.")
            }
        }
    }
}

extension AppModel {
    /// Quits and opens again (macOS gives the screen recording permission to a fresh start), with the guide back at
    /// `step`. Not while recording.
    func relaunch(guideAt step: GuideStep? = nil) {
        guard !isRecording else { return }
        change { $0.guideStep = step?.rawValue }
        let reopen = Process()
        reopen.executableURL = URL(fileURLWithPath: "/bin/sh")
        reopen.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? reopen.run()
        AppLog.write("restarting for the permissions")
        NSApp.terminate(nil)
    }
}
