import AppKit
import ApplicationCore
import EngineCore
import EngineMac
import SwiftUI

/// The settings window, as the Mac's own apps have it: one tab per subject in the toolbar. Every change is saved at
/// once in settings.json (the API key in the keychain) and holds without restarting.
@MainActor
enum SettingsWindow {
    private static var window: NSWindow?

    static func show(model: AppModel, tab: SettingsTab = .general) {
        if window == nil {
            let created = make(model: model)
            created.center()
            window = created
        }
        select(tab, in: window)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// The window with its tabs, not shown yet (`--snapshot` draws it outside the screens).
    static func make(model: AppModel) -> NSWindow {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        for tab in SettingsTab.allCases {
            let host = NSHostingController(rootView: SettingsTabView(model: model, tab: tab))
            host.sizingOptions = [.preferredContentSize]
            host.title = tab.title
            let item = NSTabViewItem(viewController: host)
            item.label = tab.title
            item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
            tabs.addTabViewItem(item)
        }
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        return window
    }

    static func select(_ tab: SettingsTab, in window: NSWindow?) {
        (window?.contentViewController as? NSTabViewController)?.selectedTabViewItemIndex =
            SettingsTab.allCases.firstIndex(of: tab) ?? 0
    }
}

enum SettingsTab: CaseIterable {
    case general, recording, assistant, skills, voices, notes, board

    var title: String {
        switch self {
        case .general: "General"
        case .recording: "Recording"
        case .assistant: "Assistant"
        case .skills: "Skills"
        case .voices: "Voices"
        case .notes: "Notes"
        case .board: "Board"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .recording: "record.circle"
        case .assistant: "sparkles"
        case .skills: "puzzlepiece.extension"
        case .voices: "waveform"
        case .notes: "doc.text"
        case .board: "checklist"
        }
    }

    /// For the pictures of `--snapshot`
    var file: String {
        switch self {
        case .general: "generale"
        case .recording: "registrazione"
        case .assistant: "assistente"
        case .skills: "skill"
        case .voices: "voci"
        case .notes: "note"
        case .board: "bacheca"
        }
    }

    /// Fixed, so the window does not jump while a tab's contents load (and the pictures of `--snapshot` match)
    var height: CGFloat {
        switch self {
        case .general: 640
        case .recording: 696
        case .assistant: 656
        case .skills: 386
        case .voices: 520
        case .notes: 560
        case .board: 386
        }
    }
}

/// One tab's contents. Also drawn by `--snapshot`, to check the look without opening the window.
struct SettingsTabView: View {
    @ObservedObject var model: AppModel
    let tab: SettingsTab

    var body: some View {
        Group {
            switch tab {
            case .general: GeneralSettings(model: model)
            case .recording: RecordingSettings(model: model)
            case .assistant: AssistantSettings(model: model)
            case .skills: SkillSettings(model: model)
            case .voices: VoiceSettings(model: model)
            case .notes: NoteSettings(model: model)
            case .board: BoardSettings(model: model)
            }
        }
        .formStyle(.grouped)
        // Notion's part makes the notes tab longer
        .frame(width: 600, height: tab == .notes && model.settings.destination == .notion ? 660 : tab.height)
    }
}

// MARK: - Pieces

/// A setting saved at once: `model.settings[keyPath:]`.
@MainActor
func setting<T>(_ model: AppModel, _ path: WritableKeyPath<ApplicationCore.Settings, T>) -> Binding<T> {
    Binding(get: { model.settings[keyPath: path] }, set: { value in model.change { $0[keyPath: path] = value } })
}

/// An optional text setting: empty means "the default".
@MainActor
func text(_ model: AppModel, _ path: WritableKeyPath<ApplicationCore.Settings, String?>) -> Binding<String> {
    Binding(
        get: { model.settings[keyPath: path] ?? "" },
        set: { value in
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            model.change { $0[keyPath: path] = trimmed.isEmpty ? nil : value }
        })
}

@MainActor
func chooseFolder(starting path: String, message: String) -> String? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.directoryURL = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    panel.message = message
    panel.prompt = "Use this folder"
    NSApp.activate()
    guard panel.runModal() == .OK, let folder = panel.url else { return nil }
    return folder.path
}

/// A folder: its path (with ~) and "Choose…".
struct FolderRow: View {
    let title: String
    let path: String
    let choose: () -> Void

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                Text((path as NSString).abbreviatingWithTildeInPath)
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    .help(path)
                Button("Choose…", action: choose)
            }
        }
    }
}

/// "Guide me" at the top of a tab: the guide's step for it, in its own window (the whole guide in General).
struct GuideLink: View {
    let model: AppModel
    var step: GuideStep?

    var body: some View {
        Section {
            HStack(spacing: 8) {
                Image(systemName: "questionmark.circle").foregroundStyle(.tint)
                Text(step == nil ? "The setup guide: one step at a time, it spots what is already done."
                    : "Not sure where to start? The guide takes you through it, step by step.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button(step == nil ? "Run the guide again" : "Guide me") {
                    GuideWindow.show(model: model, steps: step.map { [$0] } ?? GuideStep.full)
                }
            }
        }
    }
}

/// A grey explanation under a setting.
struct Note: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Tabs

private struct GeneralSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            GuideLink(model: model)
            Section {
                TextField("Your name", text: setting(model, \.recorderName), prompt: Text("First and last name"))
                Note("Used to recognize your voice on the microphone and the tasks that are yours, on the board and in the widget.")
            }
            Section {
                Picker("Notes language", selection: setting(model, \.noteLanguageSetting)) {
                    ForEach(NoteLanguage.allCases, id: \.self) { Text($0.ownName).tag($0.rawValue) }
                }
                Note("The language of the notes, the tasks and what the assistant writes for you. The app itself is in English.")
            }
            if let sparkle = model.sparkle {
                SparkleSettings(updater: sparkle, current: model.updates.current)
            } else {
                UpdateSettings(updates: model.updates)
            }
            Section("Advanced") {
                LabeledContent("Settings file") {
                    HStack(spacing: 8) {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.settingsStore.fileURL]) }
                        Button("Reload") { model.reloadSettings() }.help("After editing it by hand")
                    }
                }
                LabeledContent("App log") {
                    Button("Open") {
                        NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser
                            .appendingPathComponent("Library/Logs/notchscribe.log"))
                    }
                }
            }
        }
    }
}

private struct RecordingSettings: View {
    @ObservedObject var model: AppModel
    @State private var editing: UUID?

    private var index: Int? {
        let id = editing ?? model.settings.selectedPresetID ?? model.settings.presets.first?.id
        return model.settings.presets.firstIndex { $0.id == id }
    }

    var body: some View {
        Form {
            GuideLink(model: model, step: .permissions)
            Section {
                FolderRow(title: "Recordings", path: model.settings.recordingsFolder) {
                    if let path = chooseFolder(
                        starting: model.settings.recordingsFolder, message: "Choose where to save the recordings")
                    {
                        model.change { $0.recordingsFolder = path }
                    }
                }
                Note("One folder per recording, with audio, pictures and transcript. They stay on this Mac.")
                Toggle("Stop recording when the call ends", isOn: setting(model, \.stopsWhenCallEndsSetting))
            }
            Section("Presets") {
                Picker("Preset", selection: Binding(get: { model.settings.presets[safe: index]?.id }, set: { editing = $0 })) {
                    ForEach(model.settings.presets) { Text($0.name).tag(Optional($0.id)) }
                }
                if let index {
                    TextField("Name", text: setting(model, \.presets[index].name))
                    Picker("What it records", selection: setting(model, \.presets[index].source)) {
                        ForEach(Preset.Source.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Note("You pick the exact app, window or screen in the panel, in the Media section.")
                    Toggle("I use headphones", isOn: setting(model, \.presets[index].headphones))
                    Note("Without headphones the microphone also hears the call: the engine removes the echo.")
                    Toggle("Prepare the note after the transcript", isOn: setting(model, \.presets[index].writeNote))
                    Toggle("Recognize voices with the library", isOn: Binding(
                        get: { model.settings.presets[index].recognizeVoices == true },
                        set: { model.setVoiceRecognition($0, for: model.settings.presets[index].id) }))
                    Note("Names the voices it already knows and learns the ones named for sure. Voiceprints are "
                        + "biometric data: they stay on this Mac only (Voices tab).")
                    HStack {
                        Button("New preset") { addPreset(copying: index) }
                        Button("Delete", role: .destructive) { removePreset(index) }
                            .disabled(model.settings.presets.count < 2)
                    }
                }
            }
            .disabled(model.isRecording)
            if model.isRecording {
                Note("You can change presets when nothing is recording.")
            }
        }
    }

    private func addPreset(copying index: Int) {
        var copy = model.settings.presets[index]
        copy.id = UUID()
        copy.name = "New preset"
        copy.recognizeVoices = false
        model.change { $0.presets.append(copy) }
        editing = copy.id
    }

    private func removePreset(_ index: Int) {
        let preset = model.settings.presets[index]
        let alert = NSAlert()
        alert.messageText = "Delete the preset “\(preset.name)”?"
        alert.informativeText = "Recordings already made stay as they are."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        model.change { settings in
            settings.presets.remove(at: index)
            if settings.selectedPresetID == preset.id { settings.selectedPresetID = settings.presets.first?.id }
        }
        editing = nil
    }
}

private struct AssistantSettings: View {
    @ObservedObject var model: AppModel
    @State private var claude = "checking…"
    @State private var codex = "checking…"
    @State private var keyCheck: String?
    private var command: ClaudeCommand { model.services.processing.claudeCommand }

    var body: some View {
        Form {
            GuideLink(model: model, step: .assistant)
            Section("Who writes the note and answers in the panel") {
                Picker("Assistant", selection: Binding(
                    get: { model.settings.assistant ?? "auto" },
                    set: { model.chooseAssistant($0 == "auto" ? nil : $0) }
                )) {
                    Text("Automatic: Claude, then Codex if Claude does not work").tag("auto")
                    Text("Claude with the subscription").tag(Assistant.claude.rawValue)
                    Text("Claude with the API key").tag(Assistant.claudeAPI.rawValue)
                        .disabled(command.usesProfile)
                    Text("Codex").tag(Assistant.codex.rawValue)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                if command.usesProfile {
                    Note("The configured Claude profile uses its own sign-in. Choose the subscription to use it.")
                } else {
                    Note("With the subscription there is no pay-per-use. With the API key each note is charged to the key's "
                        + "account: the cost is written in the app log.")
                }
            }
            Section("Status") {
                LabeledContent(command.title) { Text(claude).foregroundStyle(.secondary) }
                LabeledContent("Codex") { Text(codex).foregroundStyle(.secondary) }
                LabeledContent("Anthropic API key") {
                    HStack(spacing: 8) {
                        Text(keyCheck ?? (model.services.anthropic.exists ? "in the Keychain" : "none")).foregroundStyle(.secondary)
                        if model.services.anthropic.exists {
                            Button("Test") { checkKey() }
                            Button("Change…") { model.enterAPIKey() }
                            Button("Remove") { model.removeAPIKey(); keyCheck = nil }
                        } else {
                            Button("Enter…") { model.enterAPIKey() }
                        }
                    }
                }
            }
            Section("Model") {
                Picker("For the note", selection: Binding(
                    get: { model.settings.noteModelName }, set: { value in model.change { $0.noteModel = value } }
                )) {
                    Text("Sonnet: fast").tag("sonnet")
                    Text("Opus: more accurate, slower and pricier").tag("opus")
                }
                Note("Applies to Claude, with the subscription or the key. Codex uses the model of its own configuration.")
            }
        }
        .task { await refreshStatus() }
    }

    private func refreshStatus() async {
        async let claudeNow = model.services.processing.claudeStatus()
        async let codexNow = model.services.processing.codexStatus()
        claude = await claudeNow
        codex = await codexNow
    }

    private func checkKey() {
        guard let key = model.services.anthropic.read() else { return }
        keyCheck = "testing…"
        Task {
            switch await AnthropicKey.check(key) {
            case .valid: keyCheck = "works"
            case .refused(let why): keyCheck = "refused: \(why)"
            case .unknown(let why): keyCheck = "not tested: \(why)"
            }
        }
    }
}

struct SkillSettings: View {
    let model: AppModel

    var body: some View {
        Form {
            GuideLink(model: model, step: .skills)
            Section {
                Note("notchscribe's skills teach the assistant to write a call's note (“note”) and to keep the task board "
                    + "(“tasks”). To write the notes the app always uses the copy it has inside: installing them is for "
                    + "your own sessions, when you ask Claude Code or Codex to work with your calls and tasks.")
                LabeledContent("Version in the app") { Text(SkillPackage.version ?? "not found").foregroundStyle(.secondary) }
            }
            SkillInstallSection()
        }
    }
}

/// The skills in each assistant, with Install / Update / Remove: in the settings and in the guide.
struct SkillInstallSection: View {
    var preview: [SkillPackage.Tool: SkillPackage.State]? = nil
    /// Told when the skills change (the guide's check mark)
    var changed: () -> Void = {}
    @State private var states: [SkillPackage.Tool: SkillPackage.State] = [:]
    @State private var working: SkillPackage.Tool?
    @State private var problem: String?

    var body: some View {
        Section("Installed in") {
            ForEach(SkillPackage.Tool.allCases, id: \.self) { tool in
                LabeledContent(tool.name) {
                    HStack(spacing: 8) {
                        Text(describe(states[tool])).foregroundStyle(.secondary)
                        if working == tool {
                            ProgressView().controlSize(.small)
                        } else {
                            buttons(for: tool)
                        }
                    }
                }
            }
            if let problem {
                Text(problem).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            Note("Sessions already open see the new skills only after they restart.")
        }
        .task { await refresh() }
    }

    private func describe(_ state: SkillPackage.State?) -> String {
        switch state {
        case nil: "checking…"
        case .noTool: "not on this Mac"
        case .notInstalled: "not installed"
        case .installed(let version) where SkillPackage.isCurrent(version): "installed (\(version))"
        case .installed(let version): "needs an update (\(version) → \(SkillPackage.version ?? "?"))"
        case .unknown(let why): why
        }
    }

    @ViewBuilder private func buttons(for tool: SkillPackage.Tool) -> some View {
        switch states[tool] {
        case .notInstalled, .unknown:
            Button("Install") { run(tool) { try await SkillPackage.install(on: tool) } }
                .disabled(SkillPackage.marketplace == nil)
        case .installed(let version):
            if !SkillPackage.isCurrent(version) {
                Button("Update") { run(tool) { try await SkillPackage.install(on: tool) } }
                    .disabled(SkillPackage.marketplace == nil)
            }
            Button("Remove") { run(tool) { try await SkillPackage.remove(from: tool) } }
        case nil, .noTool:
            EmptyView()
        }
    }

    private func run(_ tool: SkillPackage.Tool, _ work: @escaping () async throws -> Void) {
        working = tool
        problem = nil
        Task {
            do {
                try await work()
            } catch {
                problem = error.localizedDescription
                AppLog.write("skill: \(tool.name): \(error.localizedDescription)")
            }
            states[tool] = await SkillPackage.state(of: tool)
            working = nil
            changed()
        }
    }

    private func refresh() async {
        if let preview { states = preview; return }
        async let claude = SkillPackage.state(of: .claude)
        async let codex = SkillPackage.state(of: .codex)
        let found = await (claude, codex)
        states = [.claude: found.0, .codex: found.1]
    }
}

private struct VoiceSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("Live captions") {
                Picker("Language", selection: setting(model, \.captionLocaleSetting)) {
                    Text("Italian").tag("it_IT")
                    Text("English").tag("en_US")
                    Text("Off").tag("off")
                }
                Note("The Mac's speech recognition writes them in the panel while you record; Claude reads them too "
                    + "during the call. The final transcript is always made by the engine, afterwards.")
            }
            Section("Voice library") {
                Note("Recognizes who is speaking by their voice, even when the screen does not say. You turn it on for each "
                    + "preset, in the Recording tab. Numbers only, no audio, and only on this Mac.")
                if model.people.isEmpty {
                    Text("No voices in the library.").foregroundStyle(.secondary)
                }
                ForEach(model.people, id: \.name) { voice in
                    LabeledContent(voice.name) {
                        HStack(spacing: 8) {
                            Text(voice.prints.count == 1 ? "1 voiceprint" : "\(voice.prints.count) voiceprints")
                                .foregroundStyle(.secondary)
                            Button("Forget") { model.forgetVoice(voice.name) }
                        }
                    }
                }
            }
        }
        .onAppear { model.refreshPeople() }
    }
}

struct NoteSettings: View {
    @ObservedObject var model: AppModel

    private var destination: NoteDestination { model.settings.destination }

    private var explanation: String {
        switch destination {
        case .obsidian: "An Obsidian vault: properties at the top of the note, [[…]] links and pictures found by name."
        case .folder: "Plain Markdown, which opens in any editor (Typora, VS Code, iA Writer, GitHub): "
            + "links and pictures with paths relative to the note."
        case .notion: "One page per note in a Notion database: date, project, participants and duration in its "
            + "columns, the pictures in the text, the transcript as a page inside the note."
        }
    }

    var body: some View {
        Form {
            GuideLink(model: model, step: .notes)
            Section {
                Picker("Notes go to", selection: Binding(
                    get: { destination },
                    set: { model.chooseDestination($0) }
                )) {
                    ForEach(NoteDestination.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.radioGroup)
                Note(explanation)
            }
            if destination == .notion { NotionSettings(model: model) }
            Section {
                FolderRow(title: destination == .notion ? "Notes folder (optional)" : "Notes folder",
                          path: model.settings.vaultFolder) { model.chooseNotesFolder() }
                Note(destination == .notion
                    ? "If you also have notes in a folder (with the project map), the assistant reads them for context. "
                        + "It does not read them on Notion yet."
                    : "Call notes go here, with the transcripts in “00_Transcriptions” inside the project's "
                        + "folder. If there is a project map, it says where each project's note goes.")
            }
            if destination != .notion {
                Section("Inside the folder") {
                    TextField("Notes without a project", text: text(model, \.inboxFolder), prompt: Text(model.settings.noteInbox))
                    TextField("Pictures", text: text(model, \.attachmentsFolder), prompt: Text(model.settings.noteAttachments))
                    Note("Paths inside the notes folder; leave them empty to use the suggested ones. Pictures go "
                        + "in one subfolder per project.")
                }
            }
            TransferSection(model: model)
        }
        .onAppear { if destination == .notion { model.refreshNotion() } }
    }
}

/// Notion: the integration, the database, its properties.
struct NotionSettings: View {
    @ObservedObject var model: AppModel

    private var notion: NotionState { model.notion }
    private var connected: Bool { model.services.notion.exists || notion.account != nil }

    var body: some View {
        Section("Notion") {
            LabeledContent("Integration") {
                HStack(spacing: 8) {
                    if notion.checking { ProgressView().controlSize(.small) }
                    Text(notion.account ?? (connected ? "to be checked" : "not connected"))
                        .foregroundStyle(notion.account == nil ? .secondary : .primary)
                    Button(connected ? "Change…" : "Connect…") { model.connectNotion() }
                    if connected { Button("Disconnect") { model.disconnectNotion() } }
                }
            }
            if let problem = notion.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
            }
            if notion.account != nil {
                Picker("Database", selection: Binding(
                    get: { model.settings.notionDataSource ?? "" },
                    set: { model.chooseNotionDatabase($0.isEmpty ? nil : $0) }
                )) {
                    Text("Choose…").tag("")
                    // The chosen one even when the integration no longer sees it
                    if let id = model.settings.notionDataSource, !notion.databases.contains(where: { $0.id == id }) {
                        Text(model.settings.notionDataSourceName ?? "Chosen database").tag(id)
                    }
                    ForEach(notion.databases, id: \.id) { Text($0.name).tag($0.id) }
                }
                if let schema = notion.schema {
                    if schema.missing.isEmpty {
                        Note("Columns ready: title (“\(schema.title)”), "
                            + NotionSchema.wanted.compactMap { schema.property($0.key)?.name }.joined(separator: ", ") + ".")
                    } else {
                        LabeledContent("Missing") {
                            HStack(spacing: 8) {
                                Text(schema.missing.joined(separator: ", ")).foregroundStyle(.secondary)
                                Button("Add them") { model.prepareNotionDatabase() }
                            }
                        }
                        Note("Without these columns the note is still saved, but without that data. “Add them” creates them in the database.")
                    }
                }
                Note("Don't see the database? Open it in Notion, menu ••• › Connections, add the integration, then "
                    + "open this tab again.")
            } else if !connected {
                Note("You create it at notion.so/profile/integrations (internal integration); then share the notes "
                    + "database with it, from the ••• › Connections menu.")
            }
        }
    }
}

struct BoardSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            GuideLink(model: model, step: .board)
            Section {
                FolderRow(title: "Tasks folder", path: model.settings.boardFolder.path) {
                    if let path = chooseFolder(starting: model.settings.boardFolder.path, message: "Choose the tasks folder") {
                        model.change { $0.tasksFolder = path }
                    }
                }
                if model.settings.tasksFolder != nil {
                    Button("Back to the default folder") { model.change { $0.tasksFolder = nil } }
                }
                Note("In Backlog.md format: one file per task. Agents read it too, with the tasks skill.")
            }
            Section("Evening check") {
                Toggle("Look for tasks already done every evening", isOn: Binding(
                    get: { model.settings.checksBoard }, set: { on in model.change { $0.boardCheck = on } }))
                Note("From \(AppModel.boardCheckHour):00 (or at the first chance, if the Mac was off) "
                    + "\(model.services.processing.assistant(for: model.settings.assistant).name) compares the open tasks with the day's "
                    + "calls, documents, Claude Code and Codex sessions and commits. The ones that look done, outdated or "
                    + "duplicated show up at the top of the Board: you close them, one by one. It uses the assistant's "
                    + "subscription (with the API key you pay per use, a few cents an evening).")
            }
            Section("Widget") {
                Note("To see the board on your desktop: right-click the desktop › Edit Widgets…, search for "
                    + "“notchscribe” and drag in the size you want.")
            }
        }
    }
}

// MARK: - Settings as the window needs them

extension ApplicationCore.Settings {
    /// `stopWhenCallEnds` with its default, for a toggle
    var stopsWhenCallEndsSetting: Bool {
        get { stopsWhenCallEnds }
        set { stopWhenCallEnds = newValue }
    }

    /// `liveCaptionLocale` with its default, for a picker
    var captionLocaleSetting: String {
        get { captionLocale }
        set { liveCaptionLocale = newValue }
    }

    /// `noteLanguage` with its default, for a picker
    var noteLanguageSetting: String {
        get { notesLanguage.rawValue }
        set { noteLanguage = newValue }
    }
}

extension Array {
    subscript(safe index: Int?) -> Element? {
        guard let index, indices.contains(index) else { return nil }
        return self[index]
    }
}
