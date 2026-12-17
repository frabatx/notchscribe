import AppKit
import ApplicationCore
import Carbon
import Combine
import EngineCore
import EngineMac

// Keep the original flags working for local scripts.
private let snapshotFlags = ["--snapshot", "--istantanea"]
private let showcaseFlags = ["--showcase", "--vetrina"]

@main
enum NotchscribeMain {
    static func main() {
        let app = NSApplication.shared
        let arguments = CommandLine.arguments
        // `--snapshot FOLDER [RECORDING]`: pictures of the panel and of the icon, then quit (see Snapshot)
        if let index = arguments.firstIndex(where: snapshotFlags.contains), index + 1 < arguments.count {
            let snapshot = SnapshotDelegate(
                folder: URL(fileURLWithPath: arguments[index + 1]),
                recording: index + 2 < arguments.count ? URL(fileURLWithPath: arguments[index + 2]) : nil)
            app.delegate = snapshot
            app.setActivationPolicy(.accessory)
            app.run()
            return
        }
        // `--showcase FOLDER EXAMPLE`: the README's pictures from an invented world, in a fake home (see Showcase)
        if let index = arguments.firstIndex(where: showcaseFlags.contains), index + 2 < arguments.count {
            let showcase = ShowcaseDelegate(
                folder: URL(fileURLWithPath: arguments[index + 1]), example: URL(fileURLWithPath: arguments[index + 2]))
            app.delegate = showcase
            app.setActivationPolicy(.accessory)
            app.run()
            return
        }
        // `--prova-struttura-notion PAGINA`: builds the Notion structure in that page with the integration of the
        // keychain, writes the result in the log, quits. To try the guide's «Costruisci» for real
        if let index = arguments.firstIndex(of: "--prova-struttura-notion"), index + 1 < arguments.count {
            let page = arguments[index + 1]
            Task { @MainActor in
                do {
                    guard let client = AppServices.live.notionClient else { throw NotionError(status: 401, code: "", message: "") }
                    let calls = try await NotionStructure.build(in: page, client: client)
                    AppLog.write("Notion structure test passed: Call = \(calls)")
                } catch {
                    AppLog.write("Notion structure test failed: \(error.localizedDescription)")
                }
                NSApp.terminate(nil)
            }
            app.setActivationPolicy(.prohibited)
            app.run()
            return
        }
        // `--prova-ripresa CARTELLA`: records a few seconds in CARTELLA, makes as if macOS stopped the capture, lets it
        // start again by itself, stops and joins the pieces, then quits (nothing goes to transcription). To try the
        // starting again for real without waiting for a full disk
        if let index = arguments.firstIndex(of: "--prova-ripresa"), index + 1 < arguments.count {
            let folder = arguments[index + 1]
            Task { @MainActor in
                let model = AppModel()
                model.settings.recordingsFolder = folder
                model.queuesAfterStop = false
                // Only audio: no pictures of the screen in a trial (in memory only, the settings are not saved)
                var preset = model.recordingPreset
                preset.source = .audio
                model.settings.media = MediaChoice(preset)
                await model.start()
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                model.recordingInterrupted(NSError(domain: "prova", code: -1, userInfo: [NSLocalizedDescriptionKey: "test interruption"]))
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                await model.stop()
                AppLog.write("resume test finished")
                NSApp.terminate(nil)
            }
            app.setActivationPolicy(.prohibited)
            app.run()
            return
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        // No Dock icon: notchscribe lives in the menu bar
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel!
    private var panel: PanelController!
    private var hotKeys: HotKeys!
    private var statusItem: NSStatusItem!
    /// Updates the recording time beside the icon
    private var ticker: Timer?
    private var subscriptions = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        model = AppModel()
        model.startBoardChecks()
        startUpdates()
        setUpStatusItem()
        panel = PanelController(model: model, icon: statusItem.button) { [weak self] in self?.showMenu() }
        model.services.notifications.setUp { [weak self] folder in
            self?.model.openRecording(folder)
            self?.panel.open(pinned: true)
        }
        hotKeys = HotKeys()
        hotKeys.register(keyCode: kVK_ANSI_R, id: 1) { [weak self] in
            Task { @MainActor in self?.model.toggleRecording() }
        }
        hotKeys.register(keyCode: kVK_ANSI_M, id: 2) { [weak self] in
            Task { @MainActor in self?.model.mark() }
        }
        hotKeys.register(keyCode: kVK_ANSI_S, id: 4) { [weak self] in
            Task { @MainActor in self?.model.toggleMicrophone() }
        }
        hotKeys.register(keyCode: kVK_ANSI_B, id: 5) { [weak self] in
            Task { @MainActor in self?.model.openBoard() }
        }
        // Opens the panel even when the notch hides the icon
        hotKeys.register(keyCode: kVK_ANSI_N, id: 3) { [weak self] in
            Task { @MainActor in self?.panel.toggle(at: NSEvent.mouseLocation) }
        }
        // `open Notchscribe.app --args --show` opens the panel right away (handy the first time);
        // `--persone` opens it on the people in the voice library
        if CommandLine.arguments.contains("--persone") { model.panelTab = .people }
        // `--registrazione CARTELLA` shows a recording already transcribed, to name its voices
        if let index = CommandLine.arguments.firstIndex(of: "--registrazione"), index + 1 < CommandLine.arguments.count {
            model.showRecording(URL(fileURLWithPath: CommandLine.arguments[index + 1]))
        }
        if CommandLine.arguments.contains("--show") || model.panelTab == .people { panel.open(pinned: true) }
        // A new installation, or back from a restart asked by the guide (screen recording permission): the guide
        if !CommandLine.arguments.contains(where: snapshotFlags.contains) {
            if let step = model.settings.guideStep.flatMap(GuideStep.init(rawValue:)) {
                GuideWindow.show(model: model, start: step)
            } else if model.settingsStore.firstRun && model.settings.guideSeen != true {
                GuideWindow.show(model: model)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in MenuBarIcon.report(self?.statusItem.button) }
    }

    /// `notchscribe://registrazione?cartella=/percorso` shows a recording to name its voices,
    /// `notchscribe://bozza?cartella=/percorso` shows it and prepares its note (as “Prepare the note”),
    /// `notchscribe://persone` the people in the voice library, `notchscribe://oggi` today's tasks,
    /// `notchscribe://bacheca` the task board, `notchscribe://guida` the guide (`?passo=notes` one step): also while
    /// the app is running, unlike launch arguments.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "notchscribe" {
            let folder = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first { $0.name == "cartella" }?.value.map { URL(fileURLWithPath: $0) }
            switch url.host {
            case "registrazione":
                if let folder { model.showRecording(folder) }
            case "bozza":
                // In the queue, in the background: it never takes the place of a recording or of a draft open
                guard let folder, MeetingPackage.isPackage(folder) else { break }
                model.prepareNote(folder)
                panel.open(pinned: true)
            case "persone":
                model.panelTab = .people
                panel.open(pinned: true)
            case "oggi":
                model.panelTab = .today
                panel.open(pinned: true)
            case "bacheca":
                model.openBoard()
            case "rivedi":
                // A draft waiting to be looked at, open in the panel (the guide's example)
                if let folder { model.openDraft(folder) }
                panel.open(pinned: true)
            case "guida":
                // `notchscribe://guida`, or one step only: `notchscribe://guida?passo=notes`
                let step = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                    .first { $0.name == "passo" }?.value.flatMap(GuideStep.init(rawValue:))
                GuideWindow.show(model: model, steps: step.map { [$0] } ?? GuideStep.full)
            default:
                panel.open(pinned: true)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        panel?.open(at: NSEvent.mouseLocation)
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model.sparkle?.shouldDelayQuit == true {
            model.notify("Update waiting", detail: "Finish calls, let processing complete and review drafts before quitting.", problem: false)
            model.showingNotices = true
            panel.open(pinned: true)
            return .terminateCancel
        }
        guard model.isRecording else { return .terminateNow }
        // Close the audio files properly so the recording is not lost
        Task {
            await model.stop()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func startUpdates() {
        if let sparkle = model.sparkle {
            sparkle.objectWillChange.sink { [weak self] _ in
                self?.model.objectWillChange.send()
            }.store(in: &subscriptions)
            sparkle.start()
        } else {
            model.updates.$state.sink { state in
                switch state {
                case .checked: AppLog.write("Update check completed")
                case .verified: AppLog.write("Update download verified")
                case .failed(let reason): AppLog.write("Update failed (\(reason))")
                default: break
                }
            }.store(in: &subscriptions)
            model.updates.start()
        }
    }

    // MARK: - Menu bar

    /// A click opens the panel; a right click (or ⌃-click) the menu.
    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(iconClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem.button?.imagePosition = .imageLeading
        model.$phase.receive(on: RunLoop.main).sink { [weak self] phase in
            self?.updateIcon(phase)
        }.store(in: &subscriptions)
        // Published before the value changes: read on the next turn
        let later: (Any) -> Void = { [weak self] _ in
            DispatchQueue.main.async { if let self { self.updateIcon(self.model.phase) } }
        }
        model.$microphoneOff.receive(on: RunLoop.main).sink(receiveValue: later).store(in: &subscriptions)
        model.$jobs.receive(on: RunLoop.main).sink(receiveValue: later).store(in: &subscriptions)
        model.$drafts.receive(on: RunLoop.main).sink(receiveValue: later).store(in: &subscriptions)
        model.$notices.receive(on: RunLoop.main).sink(receiveValue: later).store(in: &subscriptions)
    }

    @objc private func iconClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            statusItem.menu = makeMenu()
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else if model.isRecording, let event, let button = statusItem.button, onMicrophone(event, in: button) {
            // While recording the microphone is a switch of its own; the time beside it opens the panel
            model.toggleMicrophone()
        } else {
            // Capture the active menu bar before the system moves the shared status item.
            panel.toggle(at: NSEvent.mouseLocation, timestamp: event?.timestamp)
        }
    }

    /// The click fell on the symbol (the microphone), not on the time: the image comes first in the button.
    private func onMicrophone(_ event: NSEvent, in button: NSStatusBarButton) -> Bool {
        let point = button.convert(event.locationInWindow, from: nil)
        return point.x <= (button.image?.size.width ?? 16) + 8
    }

    private func showMenu() {
        makeMenu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    /// Red with the time while recording, an hourglass while working, a note when a draft waits for approval.
    /// Only the symbol is coloured: the time stays in the menu bar's own colour (white on a dark bar, black on a
    /// light one). Tinting the button, or a title with its own attributes, left it black on the dark bar.
    private func updateIcon(_ phase: AppModel.Phase) {
        let (symbol, tint): (String, NSColor?) = switch phase {
        // A microphone while recording: a click on it turns it off (yellow) or on again (red)
        case .recording where model.microphoneOff: ("mic.slash.fill", .systemYellow)
        case .recording: ("mic.fill", .systemRed)
        case .processing: ("hourglass", nil)
        case .review: ("doc.text.fill", .systemOrange)
        case .failed: ("exclamationmark.triangle.fill", .systemOrange)
        // Nothing in the panel: what the background is doing, or a note waiting to be looked at
        default:
            model.jobs.next != nil ? ("hourglass", nil)
                : !model.drafts.isEmpty ? ("doc.text.fill", .systemOrange)
                : model.unreadProblem ? ("bell.badge", nil) : ("waveform.circle", nil)
        }
        if let button = statusItem.button { Self.paint(button, symbol: symbol, tint: tint) }
        statusItem.button?.toolTip = model.isRecording
            ? "Click the microphone to mute or unmute it (⌃⌥S) · click the time to open the panel"
            : "Click to open notchscribe (⌃⌥N) · right-click for the menu"
        ticker?.invalidate()
        ticker = nil
        guard case .recording(let started) = phase else {
            statusItem.button?.title = ""
            return
        }
        let tick = { [weak self] in
            guard let button = self?.statusItem.button else { return }
            // Something new in Notifications (the call's sound isn't arriving): a sign beside the time
            let time = clock(Date().timeIntervalSince(started))
            Self.paint(button, symbol: symbol, tint: tint, time: self?.model.unreadProblem == true ? "\(time) ⚠\u{FE0E}" : time)
        }
        tick()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in tick() }
        }
    }

    static func paint(_ button: NSStatusBarButton, symbol: String, tint: NSColor?, time: String? = nil) {
        var image = NSImage(systemSymbolName: symbol, accessibilityDescription: "notchscribe")
        if let tint {
            image = image?.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [tint]))
            image?.isTemplate = false
        }
        button.image = image
        button.contentTintColor = nil
        button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        button.title = time.map { " " + $0 } ?? ""
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(item(model.isRecording ? "Stop recording (⌃⌥R)" : "Record (⌃⌥R)") { [weak self] in
            self?.model.toggleRecording()
        })
        if model.isRecording {
            // The question is in the panel: one more click before the recording goes to the Trash
            menu.addItem(item("Discard recording…") { [weak self] in
                self?.model.askDiscard()
                self?.panel.open()
            })
            menu.addItem(item("Mark moment (⌃⌥M)") { [weak self] in self?.model.mark() })
            menu.addItem(item(model.microphoneOff ? "Unmute microphone (⌃⌥S)" : "Mute microphone (⌃⌥S)") { [weak self] in
                self?.model.toggleMicrophone()
            })
        }
        menu.addItem(item("Open the panel (⌃⌥N)") { [weak self] in self?.panel.open() })
        menu.addItem(item("Task board (⌃⌥B)") { [weak self] in self?.model.openBoard() })
        menu.addItem(.separator())
        menu.addItem(item("Open recordings folder") { [weak self] in
            guard let self else { return }
            NSWorkspace.shared.open(URL(fileURLWithPath: self.model.settings.recordingsFolder))
        })
        if !model.isBusy {
            menu.addItem(item("Reprocess a recording…") { [weak self] in self?.model.chooseRecordingToProcess() })
        }
        menu.addItem(.separator())
        menu.addItem(item("Setup guide…") { [weak self] in
            guard let self else { return }
            GuideWindow.show(model: self.model)
        })
        let settings = item("Settings…") { [weak self] in
            guard let self else { return }
            SettingsWindow.show(model: self.model)
        }
        settings.keyEquivalent = ","
        menu.addItem(settings)
        menu.addItem(item("Check for Updates…") { [weak self] in
            guard let self else { return }
            SettingsWindow.show(model: self.model)
            if let sparkle = self.model.sparkle { sparkle.check() }
            else { Task { await self.model.updates.check() } }
        })
        menu.addItem(.separator())
        menu.addItem(item("Quit notchscribe") { NSApp.terminate(nil) })
        return menu
    }

    private func item(_ title: String, action: @escaping () -> Void) -> NSMenuItem {
        let item = ClosureMenuItem(title: title, action: action)
        return item
    }
}

/// A menu item that runs a closure, to keep the menu code in one place.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, action handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) {
        fatalError("not used")
    }

    @objc private func run() {
        handler()
    }
}

/// A button that runs a closure, for the alerts' accessory views.
final class ClosureButton: NSButton {
    private var handler: (() -> Void)?

    convenience init(title: String, action handler: @escaping () -> Void) {
        self.init(frame: .zero)
        self.title = title
        bezelStyle = .push
        self.handler = handler
        target = self
        action = #selector(run)
    }

    @objc private func run() {
        handler?()
    }
}
