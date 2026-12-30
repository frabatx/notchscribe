import EngineCore
import Foundation

extension CaptureInput.Source {
    package var label: String {
        switch self {
        case .teams: return "Teams"
        case .app: return "An app"
        case .window: return "A window"
        case .display: return "Full screen"
        case .audio: return "Audio only"
        }
    }
}

/// A ready-made recording setup: what to capture, with which microphone, and where the note goes.
package struct Preset: Codable, Identifiable, Hashable {
    package typealias Source = CaptureInput.Source

    /// Capture without a configured assistant, voice library or note destination.
    package static func localRecording(source: Source, microphone: String?) -> Preset {
        Preset(name: source.label, source: source, microphoneID: microphone,
               headphones: false, writeNote: false, recognizeVoices: false)
    }

    package var captureInput: CaptureInput {
        CaptureInput(source: source, appID: source == .window ? windowAppBundleID : appBundleID,
                     windowTitle: windowTitle, displayID: displayID, microphoneID: microphoneID)
    }

    package var id = UUID()
    package var name: String
    package var source: Source
    /// `.app`: the app's bundle identifier (helpers starting with it are included)
    package var appBundleID: String?
    /// `.window`: the window last chosen, found again by app and title
    package var windowAppBundleID: String?
    package var windowTitle: String?
    /// `.display`: which screen (nil: the main one)
    package var displayID: UInt32?
    /// nil: the system default microphone
    package var microphoneID: String?
    /// Without headphones the microphone also hears the call: the engine removes that echo
    package var headphones: Bool
    /// Run Claude after the transcript to write the Obsidian note
    package var writeNote: Bool
    /// Obsidian folder relative to the vault; nil lets Claude choose from the content
    package var obsidianFolder: String?
    /// Name voices from the voice library and teach it the voices named for sure (off unless chosen:
    /// voiceprints of colleagues are biometric data)
    package var recognizeVoices: Bool?
}

/// What the "Media" box chose: what to record and with which microphone. Choosing a preset brings its source;
/// changing it in the box leaves the preset as it is (it used to rewrite it, and "Full screen" ended up
/// recording Teams).
package struct MediaChoice: Codable, Hashable {
    package var source: Preset.Source
    package var appBundleID: String?
    package var windowAppBundleID: String?
    package var windowTitle: String?
    package var displayID: UInt32?
    package var microphoneID: String?
    /// The chosen microphone's name, to say which one is missing when it is not connected
    package var microphoneName: String?

    package init(_ preset: Preset) {
        source = preset.source
        appBundleID = preset.appBundleID
        windowAppBundleID = preset.windowAppBundleID
        windowTitle = preset.windowTitle
        displayID = preset.displayID
        microphoneID = preset.microphoneID
    }

    package func apply(to preset: inout Preset) {
        preset.source = source
        preset.appBundleID = appBundleID
        preset.windowAppBundleID = windowAppBundleID
        preset.windowTitle = windowTitle
        preset.displayID = displayID
        preset.microphoneID = microphoneID
    }
}

package struct Settings: Codable {
    package var recorderName: String
    package var presets: [Preset]
    package var selectedPresetID: UUID?
    /// The "Media" box's choice; nil: the selected preset's own source and microphone
    package var media: MediaChoice?
    /// Where meeting packages are created (one folder per recording, as OBS recordings were)
    package var recordingsFolder: String
    package var vaultFolder: String
    package var callsBase: String?
    /// What the notes are saved as: "obsidian" (a vault), "cartella" (plain Markdown) or "notion"; nil means Obsidian
    package var noteDestination: String?
    /// The Notion database the notes go in (its data source's id) and its name, to show it. The integration's
    /// secret is in the keychain
    package var notionDataSource: String?
    package var notionDataSourceName: String?
    /// Keywords for approved Notion projects stay local, scoped to their Calls database.
    package var notionProjectHints: [String: [ProjectFields]]?
    /// The guide was gone through (or closed) once: it does not open by itself any more
    package var guideSeen: Bool?
    /// The guide's step to come back to after the app restarts by itself (for the screen recording permission)
    package var guideStep: String?
    /// The guide's example was saved once: the round from recording to note works
    package var exampleDone: Bool?
    /// Language of the live captions in the panel ("it_IT", "en_US") or "off"; nil means Italian
    package var liveCaptionLocale: String?
    /// Stop the recording by itself when the call ends (after a 10-second countdown); nil means yes
    package var stopWhenCallEnds: Bool?
    /// The task board's folder (Backlog.md layout); nil means ~/Compiti
    package var tasksFolder: String?
    /// Claude writes a short briefing when a call starts (from the vault's notes and the open tasks); nil means yes
    package var callBriefing: Bool?
    /// Who writes the notes and answers the panel's questions: "claude" (the subscription), "api" (Claude with the
    /// API key in the keychain) or "codex" only; nil means Claude, then Codex (with the ChatGPT account) when Claude
    /// cannot be used. Chosen in Settings › Assistant
    package var assistant: String?
    /// Every evening the assistant looks for tasks of the board already done (calls, sessions, commits) and proposes
    /// them on the board. Preserve the previous behaviour for pre-existing settings without this key.
    package var boardCheck: Bool?
    /// Claude's model for the note (with the subscription or the API key): "sonnet" or "opus"; nil means Sonnet.
    /// Codex uses the model of its own configuration
    package var noteModel: String?
    /// The call card in the panel (project, people, briefing, open tasks, notes to look at); nil means no:
    /// put aside on 2/11/2026 for the "Media" box, it is in the plan's backlog
    package var callCard: Bool?
    /// The language of the notes and of what the assistant writes for them: "en" or "it"; nil means Italian, the
    /// language of the notes written before the choice existed (a new installation writes "en")
    package var noteLanguage: String?

    /// Where notes without a recognised project go, relative to the notes folder (`vaultFolder`, any folder of
    /// Markdown notes); nil: "Meetings inbox" ("Inbox riunioni" with the notes in Italian)
    package var inboxFolder: String?
    /// Where the notes' pictures go, relative to the notes folder (one subfolder per project); nil: "attachments"
    /// ("allegati" with the notes in Italian)
    package var attachmentsFolder: String?

    package var notesFolder: URL { URL(fileURLWithPath: vaultFolder) }
    package var destination: NoteDestination { NoteDestination(setting: noteDestination) }
    package var noteInbox: String { SharedSettings.inbox(inboxFolder, in: notesFolder, language: notesLanguage) }
    package var noteAttachments: String { SharedSettings.images(attachmentsFolder, in: notesFolder, language: notesLanguage) }

    package var captionLocale: String { liveCaptionLocale ?? "it_IT" }
    package var notesLanguage: NoteLanguage { noteLanguage.flatMap(NoteLanguage.init(rawValue:)) ?? .italian }
    package var noteModelName: String { noteModel ?? "sonnet" }
    package var stopsWhenCallEnds: Bool { stopWhenCallEnds ?? true }
    package var makesCallBriefing: Bool { callBriefing ?? true }
    package var checksBoard: Bool { boardCheck ?? true }
    package var showsCallCard: Bool { callCard ?? false }
    package var boardFolder: URL { tasksFolder.map { URL(fileURLWithPath: $0) } ?? TaskBoard.defaultFolder }

    package static var defaults: Settings { defaults(in: .current) }

    package static func defaults(in folders: UserFolders) -> Settings {
        let presets = [
            Preset(name: "Teams call", source: .teams, headphones: true, writeNote: true),
            Preset(name: "Full screen", source: .display, headphones: true, writeNote: true),
            Preset(name: "Audio only", source: .audio, headphones: false, writeNote: true),
            // For trying things out: transcript only, nothing written in the vault
            Preset(name: "Test (transcript only)", source: .display, headphones: false, writeNote: false),
        ]
        var settings = Settings(
            recorderName: NSFullUserName(), presets: presets, selectedPresetID: presets[0].id,
            recordingsFolder: folders.recordings.path, vaultFolder: folders.notes.path)
        // A new installation: notes and live captions in English
        settings.noteLanguage = NoteLanguage.english.rawValue
        settings.liveCaptionLocale = "en_US"
        // Looking through sessions and sending evidence to the assistant is opt-in on a new Mac.
        settings.boardCheck = false
        return settings
    }

    /// The default presets of the versions before 1.1, when the app was in Italian, with their English names
    package static let italianPresetNames = [
        "Call Teams": "Teams call", "Schermo intero": "Full screen", "Solo audio": "Audio only",
        "Prova (solo trascrizione)": "Test (transcript only)",
    ]

    /// Gives the default presets left with their Italian name the English one (the presets renamed by hand stay as
    /// they are); true if something changed
    package mutating func renameItalianPresets() -> Bool {
        var changed = false
        for index in presets.indices {
            guard let english = Settings.italianPresetNames[presets[index].name],
                  !presets.contains(where: { $0.name == english }) else { continue }
            presets[index].name = english
            changed = true
        }
        return changed
    }

    /// Whether a recording's note is written after its transcript: by the preset's id and the choice saved in the
    /// recording, or, for the recordings made before, by the preset's name (also the Italian one it had before 1.1).
    /// Any doubt means no note: see `MeetingInfo.writesNote`.
    package func writesNote(for info: MeetingInfo) -> Bool {
        info.writesNote(
            presets: presets.map { PresetSummary(id: $0.id.uuidString, name: $0.name, writeNote: $0.writeNote) },
            formerNames: Settings.italianPresetNames)
    }
}
