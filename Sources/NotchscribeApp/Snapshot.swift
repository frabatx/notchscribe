import AppKit
import ApplicationCore
import EngineCore
import SwiftUI
import WidgetFeed

/// `Notchscribe --istantanea FOLDER [RECORDING]`: draws the panel ("Record", light and dark, with the
/// Media box), the voices still to recognize, a recording's voices without a name, and the menu bar icon as while recording (on a light and a
/// dark bar) into PNG files, then quits. Nothing shows on screen: the windows are drawn outside every display.
/// For checking the look without opening the panel over what the user is doing.
@MainActor
final class SnapshotDelegate: NSObject, NSApplicationDelegate, SnapshotDrawing {
    let folder: URL
    private let recording: URL?

    init(folder: URL, recording: URL?) {
        self.folder = folder
        self.recording = recording
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            await run()
            NSApp.terminate(nil)
        }
    }

    private func run() async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = AppModel()
        model.refreshMicrophones()
        await model.refreshSources()
        model.panelOpen = true
        try? await Task.sleep(for: .seconds(3))
        for (name, look) in [("chiaro", NSAppearance.Name.aqua), ("scuro", .darkAqua)] {
            await shoot(PanelView(model: model), look: look, name: "registra-\(name)")
        }
        // Notifications, with made-up ones: the real list is not touched
        do {
            let real = model.notices
            let wasOffline = model.offline
            model.offline = true
            let now = Date()
            model.notices = [
                Notice(date: now.addingTimeInterval(-300), title: "No sound from the call for 2 minutes",
                       detail: "The others' voices aren't being saved, only your microphone.", folder: "/tmp/2026-11-24 10-02-14",
                       action: .showRecording),
                Notice(date: now.addingTimeInterval(-3600), title: "Note failed · 11/24 9:30",
                       detail: "Codex failed: the model isn't available", folder: "/tmp/2026-11-24 09-30-00", action: .retryNote),
                Notice(date: now.addingTimeInterval(-90000), title: "The call's sound is back", detail: "The others' voices are being saved again.",
                       problem: false, read: true),
                Notice(date: now.addingTimeInterval(-200000), title: "Disk almost full: 14 GB free",
                       detail: "Below 20 GB macOS runs urgent clean-ups that can stop the recording.", read: true, count: 3),
            ]
            await shoot(PanelView(model: model), look: .darkAqua, name: "campanella-scuro")
            model.showingNotices = true
            for (name, look) in [("chiaro", NSAppearance.Name.aqua), ("scuro", .darkAqua)] {
                model.notices = model.notices.enumerated().map { var n = $1; n.read = $0 >= 2; return n }
                await shoot(PanelView(model: model), look: look, name: "notifiche-\(name)")
            }
            model.showingNotices = false
            model.notices = real
            model.offline = wasOffline
        }
        // The main screen, in memory only: the settings file keeps the user's choice
        do {
            var screen = model.recordingPreset
            screen.source = .display
            screen.displayID = nil
            model.settings.media = MediaChoice(screen)
            try? await Task.sleep(for: .seconds(3.5))
            await shoot(PanelView(model: model), look: .darkAqua, name: "schermo-scuro")
            // While recording: the last picture stays in the box, the meters as with someone talking
            model.phase = .recording(started: Date().addingTimeInterval(-754))
            model.media.setLevels(microphone: 0.7, call: 0.45)
            await shoot(PanelView(model: model), look: .darkAqua, name: "registrazione-scuro")
            // "Discard" pressed: the question before the recording goes to the Trash
            model.confirmingDiscard = true
            await shoot(PanelView(model: model), look: .darkAqua, name: "scarta-scuro")
            model.confirmingDiscard = false
            model.phase = .idle
            // Teams, which may be open without windows
            screen.source = .teams
            model.settings.media = MediaChoice(screen)
            try? await Task.sleep(for: .seconds(3.5))
            await shoot(PanelView(model: model), look: .darkAqua, name: "teams-scuro")
        }
        model.panelOpen = false
        // The voices still without a name, of all recordings
        model.panelTab = .people
        model.refreshPeople()
        model.refreshVoiceGroups()
        try? await Task.sleep(for: .seconds(2))
        await shoot(PanelView(model: model), look: .darkAqua, name: "persone-scuro")
        model.panelTab = .record
        if let recording {
            model.showRecording(recording)
            try? await Task.sleep(for: .seconds(2))
            await shoot(PanelView(model: model), look: .darkAqua, name: "voci-scuro")
        }
        // The newest note waiting to be looked at, with its menu "Project" (the recording given, if it has a draft:
        // a copy of one, to look at the panel without touching the real list)
        if let recording, let draft = NoteDraft.load(from: MeetingPackage(folder: recording)),
           !model.drafts.contains(where: { $0.folder == recording }) {
            model.drafts.insert(PendingDraft(folder: recording, draft: draft, date: Date()), at: 0)
        }
        if let pending = model.drafts.first {
            model.phase = .idle
            model.openDraft(pending.folder)
            try? await Task.sleep(for: .seconds(2))
            await shoot(PanelView(model: model), look: .darkAqua, name: "bozza-scuro")
            model.phase = .idle
        }
        // The board widget in its three sizes, with the real board
        model.refreshTasks()
        try? await Task.sleep(for: .seconds(2))
        let list = WidgetFeedWriter.list(tasks: model.tasks, recorder: model.settings.recorderName)
        for size in BoardWidgetSize.allCases {
            for (name, look) in [("chiaro", NSAppearance.Name.aqua), ("scuro", .darkAqua)] {
                await shoot(widget(list, size: size), look: look, name: "widget-\(size.rawValue)-\(name)")
            }
        }
        // The board with the evening check's proposals (made up), then the real board again
        let real = model.settings
        await shootBoardCheck(model)
        model.settings = real
        model.offline = false
        model.refreshTasks()
        try? await Task.sleep(for: .seconds(1))
        // The settings window, tab by tab
        model.refreshPeople()
        for tab in SettingsTab.allCases {
            for (name, look) in [("chiaro", NSAppearance.Name.aqua), ("scuro", .darkAqua)] {
                await shoot(SettingsTabView(model: model, tab: tab), look: look, name: "impostazioni-\(tab.file)-\(name)")
            }
        }
        // The guide, step by step (its checks read this Mac as it is: give them a few seconds)
        for (offset, step) in GuideStep.full.enumerated() {
            let looks: [(String, NSAppearance.Name)] = offset < 2 ? [("chiaro", .aqua), ("scuro", .darkAqua)] : [("chiaro", .aqua)]
            for (name, look) in looks {
                await shoot(GuideView(model: model, steps: GuideStep.full, start: offset, close: {}), look: look,
                            name: "guida-\(step.rawValue)-\(name)", wait: 5)
            }
        }
        // The notes tab with Notion, made up in memory (nothing saved, Notion not called)
        let saved = model.settings
        model.offline = true
        model.settings.noteDestination = NoteDestination.notion.rawValue
        model.settings.notionDataSource = "demo"
        model.settings.notionDataSourceName = "Call notes"
        model.notion = NotionState(
            account: "notchscribe in Work", databases: [.init(id: "demo", name: "Call notes"), .init(id: "altro", name: "Projects")],
            schema: NotionSchema(title: "Name", types: ["Date": "date", "Project": "select", "Participants": "multi_select", "Minutes": "number"]),
            pages: [.init(id: "p1", title: "notchscribe"), .init(id: "p2", title: "Work")])
        for (name, look) in [("chiaro", NSAppearance.Name.aqua), ("scuro", .darkAqua)] {
            await shoot(SettingsTabView(model: model, tab: .notes), look: look, name: "impostazioni-note-notion-\(name)")
        }
        await shoot(GuideView(model: model, steps: [.notes], close: {}), look: .aqua, name: "guida-notes-notion-chiaro", wait: 2)
        model.settings = saved
        model.settings = saved
        model.offline = false
        // And the whole window, with its toolbar, on the "Assistant" tab
        for (name, look) in [("chiaro", NSAppearance.Name.aqua), ("scuro", .darkAqua)] {
            let window = SettingsWindow.make(model: model)
            window.appearance = NSAppearance(named: look)
            SettingsWindow.select(.assistant, in: window)
            window.setFrameOrigin(NSPoint(x: -8000, y: -8000))
            window.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(2))
            if let frame = window.contentView?.superview,
               let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds)
            {
                frame.cacheDisplay(in: frame.bounds, to: rep)
                if let image = rep.cgImage { write(image, name: "impostazioni-finestra-\(name)") }
            }
            window.orderOut(nil)
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            for (name, look) in [("chiara", NSAppearance.Name.vibrantLight), ("scura", .vibrantDark)] {
                button.appearance = NSAppearance(named: look)
                AppDelegate.paint(button, symbol: "mic.fill", tint: .systemRed, time: "12:34")
                try? await Task.sleep(for: .seconds(0.5))
                save(button, name: "icona-barra-\(name)")
                AppDelegate.paint(button, symbol: "mic.slash.fill", tint: .systemYellow, time: "12:34")
                try? await Task.sleep(for: .seconds(0.5))
                save(button, name: "icona-barra-\(name)-muto")
            }
        }
        NSStatusBar.system.removeStatusItem(item)
    }

    /// The view on a plain background of its appearance, in a window outside the screens, drawn by the views
    /// themselves (ScreenCaptureKit does not capture a window outside the screens, and the glass needs something
    /// behind it).
    /// The board with the evening check's proposals, and the panel's "Today" pointing at them: a made-up board and
    /// map in a temporary folder, the model `offline` so that nothing is saved and nobody is asked.
    private func shootBoardCheck(_ model: AppModel) async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("istantanea-bacheca-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let notes = root.appendingPathComponent("note")
        try? FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        try? """
            ## NOVA project
            - tag: nova
            - people: Lucio Cavallin, Giulia Bianchi

            ## ACME portal
            - tag: acme
            - people: Piero Galassi Righi
            """.write(to: notes.appendingPathComponent(ProjectMap.noteName), atomically: true, encoding: .utf8)
        model.offline = true
        model.settings.recorderName = "Ferruccio Bellanti"
        model.settings.vaultFolder = notes.path
        model.settings.tasksFolder = root.appendingPathComponent("compiti").path
        let board = model.board
        try? board.prepare(labels: ["nova", "acme"])
        let me = ["Ferruccio Bellanti"]
        let made = [
            BoardTask(title: "Send Lucio the environments diagram", assignees: me, labels: ["nova"], due: "2026-12-12"),
            BoardTask(title: "Prepare the portal demo", status: BoardStatus.inProgress, assignees: me, labels: ["acme"]),
            BoardTask(title: "Review the estimates for the second release", assignees: me, labels: ["nova"]),
            BoardTask(title: "Send the release estimates", status: BoardStatus.waiting, assignees: ["Lucio Cavallin"], labels: ["nova"]),
            BoardTask(title: "Choose the component library", assignees: me, labels: ["acme"]),
            BoardTask(title: "Compare two component libraries", assignees: me, labels: ["acme"]),
            BoardTask(title: "Ask Piero for access to the repository", status: BoardStatus.waiting, assignees: ["Piero Galassi Righi"], labels: ["acme"]),
        ].compactMap { try? board.add($0) }
        model.refreshTasks()
        try? await Task.sleep(for: .seconds(1.5))
        let id = { (index: Int) in made.indices.contains(index) ? made[index].id : "?" }
        model.boardCheck = BoardCheck(lastRun: Date().addingTimeInterval(-2 * 3600), proposals: [
            .init(id: id(0), kind: "done", why: "diagram sent to Lucio on 9/12 (session “NOVA environments diagram”, commit 4e1b9c2)",
                  proof: "session of 9/12: “I sent the diagram to Lucio”"),
            .init(id: id(3), kind: "done", why: "estimates received from Lucio in the call of 9/12", proof: "call “NOVA stand-up” of 9/12"),
            .init(id: id(5), kind: "duplicate", why: "duplicate of \(id(4))", proof: "same project and same person"),
        ])
        for (name, look) in [("chiaro", NSAppearance.Name.aqua), ("scuro", .darkAqua)] {
            await shoot(BoardView(model: model).frame(width: 1160, height: 560), look: look, name: "bacheca-controllo-\(name)", wait: 2)
        }
        await shoot(TodayView(model: model).frame(width: 380).padding(14), look: .darkAqua, name: "oggi-controllo-scuro")
        model.boardCheck = BoardCheck.load(from: AppModel.boardCheckURL)
    }

    /// The icon on a bar of its appearance's colour: what the menu bar draws behind it.
    private func save(_ button: NSStatusBarButton, name: String) {
        button.layoutSubtreeIfNeeded()
        let size = button.fittingSize
        button.setFrameSize(size)
        guard let rep = button.bitmapImageRepForCachingDisplay(in: button.bounds) else { return }
        button.cacheDisplay(in: button.bounds, to: rep)
        guard let icon = rep.cgImage else { return }
        let dark = button.appearance?.name == .vibrantDark
        guard let context = CGContext(
            data: nil, width: icon.width + 16, height: icon.height + 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
        else { return }
        context.setFillColor(dark ? CGColor(gray: 0.12, alpha: 1) : CGColor(gray: 0.92, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.draw(icon, in: CGRect(x: 8, y: 4, width: icon.width, height: icon.height))
        if let image = context.makeImage() { write(image, name: name) }
    }
}
