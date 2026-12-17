import AppKit
import ApplicationCore
import Combine
import EngineCore
import EngineMac

/// Shared state observed by the panel, menu bar and settings. Each feature
/// handles its own work in the corresponding AppModel extension.
@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case recording(started: Date)
        /// The recording is being closed (a second or two); transcript and note are then made in the background
        case processing(String)
        /// A draft opened from "To approve": the user saves it in Obsidian or discards it
        case review(NoteDraft, folder: URL)
        case done(note: URL?, folder: URL)
        case failed(String, folder: URL?)
    }

    @Published var phase: Phase = .idle {
        didSet {
            guard phase != oldValue else { return }
            showingNotices = false
            updateMedia()
            // Another recording, or none: what was playing stops, and its voices start again from their first piece
            if Self.folder(of: phase) != Self.folder(of: oldValue) {
                stopVoice(resetOrder: true)
            }
        }
    }
    @Published var settings: Settings

    // MARK: - Panel and media

    /// Keeps the device observer alive while the model uses it.
    var microphoneObservation: AnyObject?
    @Published var microphones: [Microphone] = []
    @Published var sources: [SourceOption] = []

    enum PanelTab { case record, today, people }
    /// What the panel shows when nothing is going on: the recording choices, today's tasks, the people
    @Published var panelTab = PanelTab.record { didSet { updateMedia() } }
    /// The panel is on screen (told by the panel itself): the preview runs only then
    var panelOpen = false {
        didSet {
            guard panelOpen != oldValue else { return }
            if !panelOpen { showingNotices = false }
            updateMedia()
            // Folders made meanwhile (by hand, in Obsidian) show up in "Goes in"
            if panelOpen { refreshDraftFolders() }
        }
    }
    let services: AppServices
    let updates = UpdateController(current: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown")
    private(set) lazy var sparkle: SparkleUpdates? = SparkleUpdates.configured && !offline
        ? SparkleUpdates { [weak self] in self?.updateBlocked ?? true } : nil

    private var updateBlocked: Bool {
        if case .review = phase { return true }
        return isBusy || capture.starting || jobs.next != nil || !drafts.isEmpty || savingNote
            || transferTask != nil || boardChecking || teamsCallActive
    }
    /// The preview, its words and the sound meters of the "Media" box
    let media: MediaMonitor
    /// The picture in the "Media" box, or only its choices
    @Published var showsPreview = true

    /// The chosen microphone whose "not connected" the user clicked away (kept across restarts)
    @Published private(set) var hiddenMicrophoneNote = UserDefaults.standard.string(forKey: "microfonoAvvisoNascosto")

    /// Pictures made up for the documentation: nothing is asked to Notion
    var offline = false

    // MARK: - Recording and call detection

    let settingsStore = SettingsStore(folders: .current, log: AppLog.write)
    let capture: RecordingSession<CGImage>
    let callMonitor = CallMonitor()
    let cardActivity = CallCardActivity()
    @Published var captions = LiveCaptions()
    @Published var markers = 0
    /// A Teams call is using the microphone right now
    @Published var teamsCallActive = false
    /// Set when something deserves the user's attention (call started or ended): the panel opens
    @Published var prompt: String?
    /// The call being recorded is over: the recording stops by itself at this time, unless the user says no
    @Published var autoStopAt: Date?
    /// Words for the next ⭐ ("budget!", "chiedere a Luca")
    @Published var markNote = ""
    /// The recorder turned the microphone off: what they say is not saved
    @Published var microphoneOff = false
    /// Keeps the panel open while recording, to follow the live captions
    @Published var keepOpen = false
    /// "Discard" pressed: the panel asks whether the recording really goes to the Trash
    @Published var confirmingDiscard = false
    /// During a Teams call or a recording: the meeting, its project and the notes to look at
    @Published var callCard: CallCard?
    /// After the stop the recording goes to transcription; not in the trial of the starting again (--prova-ripresa)
    var queuesAfterStop = true

    // MARK: - Transcripts and notes

    let jobWorker: RecordingWorkflow
    @Published var jobs = RecordingJobs()
    /// The notes waiting to be looked at ("To approve"), newest first
    @Published var drafts: [PendingDraft] = []
    /// The engine's transcript of the last recording, shown in the panel
    @Published var transcript: [TranscriptLine] = []
    /// Points the recorder wants in the note for sure: written during or after the call, given to Claude with the draft
    @Published var notePoints = NotePoints()
    /// The folders "Goes in" offers for the open draft: the project's folders as they are on disk now (a folder made
    /// by hand shows up at once), the note's own folder first if it is a new one.
    @Published var draftFolders: [String] = []
    /// The project folder of the open draft, for the menu's titles
    @Published var draftProjectFolder = ""
    /// The open draft's folder is not on disk yet: it is made when the note is saved
    @Published var draftFolderIsNew = false
    /// The assistant is looking for a folder ("Ask for a new folder")
    @Published var askingFolder = false
    /// A problem with the open draft's folder, shown in the draft (a click hides it)
    @Published var warningForDraft: String?
    /// Notion, when the notes go there: the integration, the databases it sees, the chosen one's properties
    @Published var notion = NotionState()
    /// A note being written to a service (Notion): the panel waits
    @Published var savingNote = false
    /// "Bring in your existing calls": where it is
    @Published var transfer = TransferState()
    var transferTask: Task<Void, Never>?

    // MARK: - People and voices

    let voiceActivity = VoiceActivity()
    let voicePlayer: VoicePlayer
    @Published var people: [KnownVoice] = []
    /// Names fixed by hand, wrong → right
    @Published var nameCorrections: [String: String] = [:]
    /// The voices without a name of every recording kept for it (and of the one shown), grouped by how they sound
    @Published var voiceGroups: [VoiceGroup] = []
    /// The voice group being listened to before naming it, and where its piece starts ("2/11 · 05:15")
    @Published var playingVoice: String?
    @Published var playingAt: String?

    // MARK: - Task board

    /// The task board, as last read from its folder
    @Published var tasks: [BoardTask] = []
    /// The projects of the vault's map, for the board's tags
    @Published var projects: [ProjectMap.Project] = []
    /// "+ compito" in the panel (kept here, not in the view: the panel measures a copy of its views)
    @Published var newTaskTitle = ""
    @Published var newTaskProject = ""
    @Published var newTaskPerson = ""
    @Published var newTaskWhen = TaskWhen.none
    @Published var boardError: String?
    /// Claude looking at a task written in the panel before it goes on the board
    enum TaskCheckState: Equatable {
        case idle
        case checking(String)
        case asking(TaskCheck)
        case failed(String, text: String)
    }
    @Published var taskCheckState = TaskCheckState.idle
    /// The task Claude completed, editable while answering its questions
    @Published var pendingTask = BoardTask(title: "")
    /// Watches the board folder and tracks the pending quick task.
    let boardActivity = BoardActivity()
    /// How many tasks the last saved note put on the board
    @Published var tasksFromCall = 0
    /// Tasks of the board the saved call closed (ticked by the user)
    @Published var tasksClosedByCall = 0
    /// The evening check of the board: when it ran and the tasks it found done, waiting for a tick (AppModel+BoardCheck)
    @Published var boardCheck = BoardCheck.load(from: AppModel.boardCheckURL)
    @Published var boardChecking = false
    var boardCheckTimer: Timer?

    // MARK: - Notifications

    /// Everything the app had to tell (a problem during a recording, a note that failed), newest first: the
    /// "Notifications" section, in place of lines popping up over the panel
    @Published var notices: [Notice] = []
    /// The panel shows the notifications in place of its content
    @Published var showingNotices = false

    // MARK: - Startup and settings

    /// The board read again after a change in the settings window (see `change`)
    private var settingsRefresh: Task<Void, Never>?

    /// The showcase supplies its own settings and sources. It never needs a
    /// live microphone observer, call timer or background refresh at startup.
    convenience init(preview settings: Settings) {
        self.init(preview: settings, services: .live)
    }

    convenience init() {
        self.init(services: .live)
    }

    init(preview: Settings? = nil, services: AppServices) {
        self.services = services
        capture = RecordingSession(service: services.capture, trash: services.trash)
        jobWorker = RecordingWorkflow(processing: services.processing, secret: services.anthropic,
                                      notifications: services.notifications)
        voicePlayer = VoicePlayer(audio: services.makePlayback())
        media = MediaMonitor(capture: services.capture, devices: services.devices)
        if let preview {
            settings = preview
            offline = true
            return
        }
        notices = NoticeList.load(from: Self.noticesURL)
        settings = settingsStore.load()
        sayIfSettingsBroken()
        if settings.destination == .notion { refreshNotion() }
        refreshMicrophones()
        watchMicrophones()
        loadPendingDrafts()
        Task { await refreshSources() }
        refreshTasks()  // also writes the widget's list and starts watching the board
        callMonitor.start(for: self)
    }

    /// A change from the settings window, saved at once. When it touches the name, the notes or the board, the
    /// board (and the widget's list) is read again after a pause: a name is typed one letter at a time.
    func change(_ edit: (inout Settings) -> Void) {
        let before = settings
        edit(&settings)
        settingsStore.save(settings)
        if before.recorderName != settings.recorderName || before.vaultFolder != settings.vaultFolder
            || before.tasksFolder != settings.tasksFolder
        {
            settingsRefresh?.cancel()
            settingsRefresh = Task {
                try? await Task.sleep(for: .seconds(0.8))
                guard !Task.isCancelled else { return }
                refreshTasks()
            }
        }
    }

    func reloadSettings() {
        settings = settingsStore.load()
        sayIfSettingsBroken()
    }

    /// The settings file could not be read and was kept aside: said in the panel (not over a recording's phase).
    private func sayIfSettingsBroken() {
        guard let copy = settingsStore.takeBrokenCopy() else { return }
        notify("Your settings file couldn't be read", detail: "The defaults are in use. It's kept as \(copy.lastPathComponent) "
            + "beside it: fix it, rename it settings.json and press Reload in Settings.")
    }

    func setHiddenMicrophoneNote(_ id: String?) {
        hiddenMicrophoneNote = id
        UserDefaults.standard.set(id, forKey: "microfonoAvvisoNascosto")
    }

    // MARK: - Navigation

    var isRecording: Bool {
        if case .recording = phase { return true }
        return false
    }

    /// Recording or closing a recording. Transcribing and drafting happen in the background and block nothing.
    var isBusy: Bool {
        switch phase {
        case .recording, .processing: return true
        default: return false
        }
    }

    /// The recording shown after it was transcribed (or with its draft)
    var shownFolder: URL? { Self.folder(of: phase) }

    private static func folder(of phase: Phase) -> URL? {
        switch phase {
        case .review(_, let folder), .done(_, let folder): return folder
        default: return nil
        }
    }

    static let permissionMessage =
        "notchscribe needs permission to record the screen and audio: turn it on in System Settings, then reopen the app"

    func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func dismiss() {
        if !isBusy { phase = .idle }
        prompt = nil
    }

    /// In Obsidian for a vault, otherwise with the Mac's app for Markdown files.
    func openNote(_ note: URL) {
        NSWorkspace.shared.open(noteLink(note))
    }

    /// The address that opens a saved note: Obsidian's for a vault, the file itself for a plain folder.
    func noteLink(_ note: URL) -> URL {
        BoardTask.noteLink(note, obsidian: settings.destination == .obsidian)
    }

    func open(_ file: URL) {
        NSWorkspace.shared.open(file)
    }

    func reveal(_ folder: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }
}
