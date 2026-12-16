import AppKit
import ApplicationCore
import EngineCore
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import WidgetFeed

/// `Notchscribe --showcase FOLDER EXAMPLE`: the pictures and the animations of the public README, drawn from an
/// invented world (Sara Neri, the Alfa project, the guide's example call, a small board) and never from this Mac's
/// data. It refuses to run unless the home folder is a fake one (`CFFIXED_USER_HOME`, prepared by
/// `scripts/render-showcase.sh`): settings, voices, board and recordings are then read and written there. Nothing shows on
/// screen, nothing is asked to an assistant or to Notion, the screen is never captured. EXAMPLE is `resources/example`.
@MainActor
final class ShowcaseDelegate: NSObject, NSApplicationDelegate, SnapshotDrawing {
    static let user = "Sara Neri"
    let folder: URL
    private let example: URL
    private let home = URL(fileURLWithPath: NSHomeDirectory())

    init(folder: URL, example: URL) {
        self.folder = folder
        self.example = example
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            if ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] == nil {
                FileHandle.standardError.write(Data("--showcase needs a fake home folder (scripts/render-showcase.sh)\n".utf8))
            } else {
                await run()
            }
            NSApp.terminate(nil)
        }
    }

    // MARK: - The invented world

    private var notes: URL { home.appendingPathComponent("Notes") }
    private var recordings: URL { home.appendingPathComponent("Movies") }
    private var call: URL { recordings.appendingPathComponent("2026-11-24 10-02-14") }

    private func run() async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = AppModel(preview: .defaults)
        model.settings.recorderName = Self.user
        model.settings.vaultFolder = notes.path
        model.settings.recordingsFolder = recordings.path
        model.settings.tasksFolder = home.appendingPathComponent("Tasks").path
        model.settings.noteLanguage = NoteLanguage.english.rawValue
        var media = MediaChoice(model.recordingPreset)
        media.source = .teams
        model.settings.media = media
        stage(model)
        writeVault()
        writeVoices()
        let tasks = writeBoard(model)
        writeCall(closing: tasks)
        let slide = NSImage(contentsOf: example.appendingPathComponent("frames/frame_000240.jpg"))?
            .cgImage(forProposedRect: nil, context: nil, hints: nil)

        // Before the call: the panel with Teams chosen and the slide in the Media box
        model.media.show(slide)
        stage(model)
        for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            await shoot(PanelView(model: model), look: look, name: "panel-\(name)")
        }
        await recordingAnimation(model)
        model.media.show(nil)

        // After the call: the voices to name, then the note's draft
        model.phase = .idle
        model.showRecording(call)
        try? await Task.sleep(for: .seconds(1.5))
        await shoot(PanelView(model: model), look: .darkAqua, name: "transcript-dark")
        model.phase = .idle
        model.refreshTasks()
        if let draft = NoteDraft.load(from: MeetingPackage(folder: call)) {
            model.drafts = [PendingDraft(folder: call, draft: draft, date: Date())]
            model.openDraft(call)
            try? await Task.sleep(for: .seconds(1.5))
            for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                await shoot(PanelView(model: model), look: look, name: "draft-\(name)")
            }
        }
        model.phase = .idle
        model.drafts = []

        // The other tabs of the panel, the board, the widget
        model.refreshTasks()
        model.panelTab = .today
        try? await Task.sleep(for: .seconds(1))
        for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            await shoot(PanelView(model: model), look: look, name: "today-\(name)")
        }
        model.panelTab = .people
        model.refreshPeople()
        try? await Task.sleep(for: .seconds(1))
        for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            await shoot(PanelView(model: model), look: look, name: "people-\(name)")
        }
        model.panelTab = .record
        for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            await shoot(BoardView(model: model).frame(width: 1160, height: 480), look: look, name: "board-\(name)", wait: 1.5)
        }
        let list = WidgetFeedWriter.list(tasks: model.tasks, recorder: Self.user)
        for size in BoardWidgetSize.allCases {
            for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                await shoot(widget(list, size: size), look: look, name: "widget-\(size.rawValue)-\(name)")
            }
        }

        // Settings and guide: what a new user sees (the checks read this fake home)
        for tab in [SettingsTab.general, .recording, .notes, .voices, .board] {
            await shoot(SettingsTabView(model: model, tab: tab), look: .aqua, name: "settings-\(tab)-light")
        }
        var steps: [CGImage] = []
        for (offset, step) in GuideStep.full.enumerated() {
            if let image = await shoot(GuideView(model: model, steps: GuideStep.full, start: offset, close: {}), look: .aqua,
                                       name: "guide-\(step.rawValue)-light", wait: 3) {
                steps.append(image)
            }
        }
        animate(steps, delays: Array(repeating: 2.2, count: steps.count), name: "guide")
        menuBarIcons()

        // The cover: the panel while recording and the note's draft, on the app's colours
        if let recording = NSImage(contentsOf: folder.appendingPathComponent("recording-dark.png")),
           let draft = NSImage(contentsOf: folder.appendingPathComponent("draft-dark.png")) {
            await shoot(ShowcaseCover(recording: recording, draft: draft), look: .darkAqua, name: "cover", wait: 1)
        }
    }

    /// The vault: the project map and one older note of the same meeting.
    private func writeVault() {
        let project = notes.appendingPathComponent("Projects/Project Alfa/Calls")
        try? FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: notes.appendingPathComponent("Projects/Beta Portal/Calls"), withIntermediateDirectories: true)
        try? """
            ## Project Alfa
            - client: Contoso
            - tag: alfa
            - keywords: Alfa, ERP, release
            - people: Giulia Bianchi, Marco Verdi
            - Teams meetings: [Alfa] Weekly sync
            - vault: Projects/Project Alfa

            ## Beta Portal
            - client: ACME
            - tag: beta
            - people: Lucio Cavallin
            - vault: Projects/Beta Portal
            """.write(to: notes.appendingPathComponent(ProjectMap.noteName), atomically: true, encoding: .utf8)
        try? """
            ---
            tags: [meeting]
            date: 2026-11-17T10:00
            project: Project Alfa
            participants:
              - Giulia Bianchi
              - Marco Verdi
            meeting: "[Alfa] Weekly sync"
            ---
            # 2026-11-17 - Weekly sync

            ## Summary

            Test environment ready by Friday; the ERP credentials have been requested from the client.
            """.write(to: project.appendingPathComponent("2026-11-17 - Weekly sync.md"), atomically: true, encoding: .utf8)
    }

    /// The voice library: the people of the example, with a few prints each (numbers only, made up).
    private func writeVoices() {
        func person(_ name: String, _ prints: [(String, String, Double)]) -> String {
            let list = prints.map { kind, date, seconds in
                #"{"vector":[0.1,0.2,0.3],"kind":"\#(kind)","seconds":\#(seconds),"date":"\#(date)","source":"showcase"}"#
            }
            return #"{"name":"\#(name)","prints":[\#(list.joined(separator: ","))]}"#
        }
        let people = "[" + [
            person(Self.user, [("microphone", "2026-11-24", 200), ("microphone", "2026-11-17", 310), ("microphone", "2026-11-10", 260)]),
            person("Giulia Bianchi", [("call", "2026-11-24", 408), ("call", "2026-11-17", 520)]),
            person("Marco Verdi", [("call", "2026-11-24", 324), ("call", "2026-11-17", 290), ("call", "2026-11-10", 300)]),
            person("Lucio Cavallin", [("call", "2026-11-19", 610)]),
        ].joined(separator: ",") + "]"
        guard let voices = try? JSONDecoder().decode([KnownVoice].self, from: Data(people.utf8)) else { return }
        try? FileManager.default.createDirectory(at: VoiceLibrary.defaultURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? VoiceLibrary(voices: voices).save()
    }

    /// The board: a few tasks of Sara and of the others, some late, one due today. Returns them, with their ids.
    private func writeBoard(_ model: AppModel) -> [BoardTask] {
        let board = model.board
        try? board.prepare(labels: ["alfa", "beta"])
        let me = [Self.user]
        let today = Self.day(0)
        return [
            BoardTask(title: "Prepare the Alfa release plan", status: BoardStatus.inProgress, assignees: me, labels: ["alfa"], due: Self.day(-2)),
            BoardTask(title: "Review the Beta Portal estimates", assignees: me, labels: ["beta"], due: today),
            BoardTask(title: "Send Lucio the questions about the catalog", assignees: me, labels: ["beta"], due: Self.day(-4)),
            BoardTask(title: "Prepare the dashboard spec", assignees: me, labels: ["alfa"], due: Self.day(3)),
            BoardTask(title: "Send the test credentials", status: BoardStatus.waiting, assignees: ["Giulia Bianchi"], labels: ["alfa"], due: Self.day(1)),
            BoardTask(title: "Confirm the demo date", status: BoardStatus.waiting, assignees: ["Lucio Cavallin"], labels: ["beta"]),
            BoardTask(title: "Choose the reporting tool", status: BoardStatus.done, assignees: me, labels: ["alfa"]),
        ].compactMap { try? board.add($0) }
    }

    /// The example call among the recordings: transcript with Sara as the recorder, the slide, and the note's draft
    /// as the assistant would write it (with the tasks found and one task of the board it closes).
    private func writeCall(closing tasks: [BoardTask]) {
        let manager = FileManager.default
        try? manager.createDirectory(at: call, withIntermediateDirectories: true)
        try? manager.copyItem(at: example.appendingPathComponent("frames"), to: call.appendingPathComponent("frames"))
        let transcript = (try? String(contentsOf: example.appendingPathComponent("transcript.md"), encoding: .utf8)) ?? ""
        try? transcript.replacingOccurrences(of: "{{RECORDER}}", with: Self.user).replacingOccurrences(of: "{{DATE}}", with: "2026-11-24")
            .write(to: call.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
        let started = ISO8601DateFormatter().date(from: "2026-11-24T09:02:14Z") ?? Date()
        try? MeetingPackage(folder: call).writeInfo(MeetingInfo(
            title: "[Alfa] Weekly sync", started: started, recorder: Self.user, source: "teams", preset: "Teams call",
            headphones: true, obsidianFolder: nil, windowTitles: ["[Alfa] Weekly sync | Contoso | sara@example.com"],
            voiceLibrary: true))
        try? """
            # 2026-11-24 - Weekly sync

            ## Summary

            The first version of Alfa ships on Monday, November 30, without the ERP integration: better to ship less \
            than to wait. The integration stays on December 7 only if the test credentials arrive by Wednesday. The \
            report format is still open and will be decided at Friday's demo.

            ## Positions

            - **Giulia Bianchi:** ship on Monday without the integration, the client wants to see something before the \
            end of the month; management asks for the monthly PDF.
            - **Marco Verdi:** a full week of testing on the integration, not to be squeezed; a dashboard updated every \
            day would take less effort than the PDF.
            - **Sara Neri:** shows the plan (November 30, December 7, reports to be decided) and fixes Monday's date.

            ## Conclusions

            - **First version:** decided, Monday without the integration.
            - **Integration:** December 7, only with the credentials by Wednesday.
            - **Reports:** open, to be decided at Friday's demo.

            ## Action items

            - [ ] Giulia Bianchi: ask the client for the credentials (today)
            - [ ] Giulia Bianchi: send the call summary (by tonight)
            - [ ] Marco Verdi: prepare the demo with a sample dashboard (Friday)
            - [ ] Sara Neri: update the release plan and share it
            """.write(to: call.appendingPathComponent("nota-bozza.md"), atomically: true, encoding: .utf8)
        let plan = tasks.first { $0.title.hasPrefix("Prepare the Alfa release plan") }?.id ?? "TASK-1"
        let json: [String: Any] = [
            "target": "Projects/Project Alfa/Calls/2026-11-24 - Weekly sync.md",
            "why": "Teams meeting “[Alfa] Weekly sync”, like the note of November 17",
            "alternatives": [["folder": "Projects/Project Alfa", "why": "the project's folder"]],
            "images": [["from": "frames/frame_000240.jpg", "to": "2026-11-24 - Weekly sync - plan.jpg"]],
            "tasks": [
                ["title": "Update the release plan with the new dates and share it", "person": Self.user, "project": "alfa",
                 "due": Self.day(1), "quote": "I'll update the release plan with the new dates"],
                ["title": "Ask the client for the test credentials", "person": "Giulia Bianchi", "project": "alfa", "due": Self.day(0),
                 "quote": "I'll ask the client myself today"],
                ["title": "Prepare the demo with a sample dashboard", "person": "Marco Verdi", "project": "alfa", "due": Self.day(3),
                 "quote": "I'll have the demo ready for Friday morning"],
            ],
            "closes": [["id": plan, "why": "the plan was shown and discussed in the call",
                        "quote": "Let me show you the plan we prepared"]],
        ]
        if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted]) {
            try? data.write(to: call.appendingPathComponent("nota-bozza.json"))
        }
    }

    /// What the panel offers to record: the Mac's own list is replaced by an invented one (Teams with the example
    /// meeting), again before every picture since the app refreshes it by itself.
    private func stage(_ model: AppModel) {
        model.sources = [
            SourceOption(kind: .teams, label: "Teams: [Alfa] Weekly sync"),
            SourceOption(kind: .display(id: CGMainDisplayID()), label: "Main screen"),
            SourceOption(kind: .audio, label: "Audio only"),
        ]
    }

    /// A day from today, as the board writes it
    private static func day(_ offset: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date().addingTimeInterval(Double(offset) * 86_400))
    }

    // MARK: - The recording, frame by frame

    /// The panel while recording: the captions come in word by word, a moment is marked, a point for the note is
    /// written. One animated GIF, and the last frame as a picture.
    private func recordingAnimation(_ model: AppModel) async {
        let said: [(String, String?, String)] = [
            ("Call", "Giulia Bianchi", "So I'd suggest we ship on Monday without the integration."),
            ("Call", "Marco Verdi", "Fine by me, but I want a full week of testing on the integration."),
            ("Call", "Giulia Bianchi", "Agreed: December seventh holds only if the credentials arrive by Wednesday."),
            ("Tu", nil, "Perfect, I'm marking this: Monday's date doesn't move."),
        ]
        var frames: [CGImage] = []
        var delays: [Double] = []
        var lines: [LiveLine] = []
        var elapsed = 3 * 60.0 + 51
        model.markers = 0
        model.markNote = ""
        model.notePoints.text = ""
        for (index, (speaker, name, text)) in said.enumerated() {
            let words = text.split(separator: " ").map(String.init)
            let steps = stride(from: 3, through: words.count, by: 3).map { $0 } + (words.count % 3 == 0 ? [] : [words.count])
            for count in steps {
                let line = LiveLine(speaker: speaker, text: words.prefix(count).joined(separator: " "), isFinal: count == words.count,
                                    start: elapsed, name: name)
                model.captions.lines = lines + [line]
                elapsed += 1.4
                model.phase = .recording(started: Date().addingTimeInterval(-elapsed))
                let wave = Float(index % 2 == 0 ? 0.55 : 0.35) + Float(count % 4) * 0.08
                model.media.setLevels(microphone: speaker == "Tu" ? wave : 0.08, call: speaker == "Tu" ? 0.05 : wave)
                if frames.isEmpty { stage(model) }
                if let image = await shoot(PanelView(model: model), look: .darkAqua, name: nil, wait: 0.35) {
                    frames.append(image)
                    delays.append(count == words.count ? 1.1 : 0.32)
                }
            }
            lines.append(LiveLine(speaker: speaker, text: text, isFinal: true, start: elapsed, name: name))
            // After Sara's line: the moment is marked, with a few words, and a point for the note is written
            if speaker == "Tu" {
                for typed in ["Monday", "Monday's date", "Monday's date is fixed"] {
                    model.markNote = typed
                    if let image = await shoot(PanelView(model: model), look: .darkAqua, name: nil, wait: 0.3) {
                        frames.append(image)
                        delays.append(0.35)
                    }
                }
                model.markers = 1
                model.markNote = ""
                for typed in ["ask who", "ask who sends the summary to the client"] {
                    model.notePoints.text = typed
                    if let image = await shoot(PanelView(model: model), look: .darkAqua, name: nil, wait: 0.3) {
                        frames.append(image)
                        delays.append(typed.count > 20 ? 2.4 : 0.4)
                    }
                }
            }
        }
        if let last = frames.last { write(last, name: "recording-dark") }
        animate(frames, delays: delays, name: "recording")
        model.captions.lines = []
        model.markers = 0
        model.notePoints.text = ""
    }

    // MARK: - Drawing

    private func menuBarIcons() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        guard let button = item.button else { return }
        for (name, look) in [("light", NSAppearance.Name.vibrantLight), ("dark", .vibrantDark)] {
            button.appearance = NSAppearance(named: look)
            AppDelegate.paint(button, symbol: "mic.fill", tint: .systemRed, time: "12:34")
            button.layoutSubtreeIfNeeded()
            button.setFrameSize(button.fittingSize)
            if let rep = button.bitmapImageRepForCachingDisplay(in: button.bounds) {
                button.cacheDisplay(in: button.bounds, to: rep)
                if let icon = rep.cgImage { write(icon, name: "menubar-icon-\(name)") }
            }
        }
    }

    /// An animated GIF that loops, every frame with its own pause (in seconds). Frames of different sizes are drawn
    /// on the size of the first one.
    private func animate(_ frames: [CGImage], delays: [Double], name: String) {
        guard let first = frames.first else { return }
        let url = folder.appendingPathComponent(name + ".gif")
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames.count, nil)
        else { return }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for (frame, delay) in zip(frames, delays) {
            let image = frame.width == first.width && frame.height == first.height ? frame : fitted(frame, to: first)
            CGImageDestinationAddImage(destination, image, [kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary)
        }
        CGImageDestinationFinalize(destination)
    }

    private func fitted(_ image: CGImage, to model: CGImage) -> CGImage {
        guard let context = CGContext(data: nil, width: model.width, height: model.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
        else { return image }
        context.setFillColor(CGColor(gray: 0.95, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: model.width, height: model.height))
        context.draw(image, in: CGRect(x: 0, y: model.height - image.height, width: image.width, height: image.height))
        return context.makeImage() ?? image
    }
}

/// The README's cover: name, what it does in one line, and two panels side by side.
private struct ShowcaseCover: View {
    let recording: NSImage
    let draft: NSImage

    var body: some View {
        HStack(spacing: 64) {
            VStack(alignment: .leading, spacing: 26) {
                HStack(spacing: 16) {
                    Image(systemName: "waveform.circle.fill").font(.system(size: 60)).foregroundStyle(.white)
                    Text("notchscribe").font(.system(size: 62, weight: .bold)).foregroundStyle(.white)
                }
                Text("Records your calls, transcribes them\non your Mac and drafts the note,\nready for you to approve.")
                    .font(.system(size: 28, weight: .medium)).foregroundStyle(.white.opacity(0.88)).lineSpacing(6)
                VStack(alignment: .leading, spacing: 14) {
                    point("lock.shield", "Audio and voices stay on your Mac")
                    point("person.2.wave.2", "Who's speaking, by name")
                    point("checklist", "Note and tasks: you decide what to save")
                    point("folder", "Obsidian, a Markdown folder or Notion")
                }
                .padding(.top, 10)
            }
            .frame(width: 600, alignment: .leading)
            HStack(alignment: .top, spacing: 26) {
                panel(recording)
                panel(draft).padding(.top, 70)
            }
        }
        .padding(.horizontal, 70)
        .frame(width: 1720, height: 880)
        .background(LinearGradient(
            colors: [Color(red: 0.10, green: 0.11, blue: 0.19), Color(red: 0.22, green: 0.16, blue: 0.40)],
            startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private func point(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 24, weight: .medium)).foregroundStyle(Color(red: 0.62, green: 0.72, blue: 1))
                .frame(width: 34)
            Text(text).font(.system(size: 23)).foregroundStyle(.white.opacity(0.92))
        }
    }

    private func panel(_ image: NSImage) -> some View {
        let height: CGFloat = 640
        let width = height * image.size.width / max(image.size.height, 1)
        return Image(nsImage: image).resizable().frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 30, y: 16)
    }
}
