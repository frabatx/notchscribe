import AppKit
import ApplicationCore
import AVFoundation
import DesktopFixtures
import EngineCore
import EngineMac
import ScreenCaptureKit

enum DesktopMeetings {
    static var root: URL {
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--test-record"), index + 1 < args.count {
            return URL(fileURLWithPath: args[index + 1]).appendingPathComponent("meetings")
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Notchscribe Desktop")
    }
}

private struct Selection: Decodable {
    let source: String
    let mic: String
    let locale: String
    let recognize: Bool?

    func kind(_ filter: SCContentFilter?) -> CaptureInput.Source {
        if source == "audio" { return .audio }
        if source.hasPrefix("app:") || source.hasSuffix(":app") || filter?.style == .application { return .app }
        if filter?.style == .window { return .window }
        return .display
    }
}

@MainActor private final class DesktopRecording {
    static let shared = DesktopRecording()
    private typealias Recorder = any MeetingRecorder<CGImage>
    private var callback: Callback?
    private var token: Int32 = 0
    private var session: RecordingSession<CGImage>?
    private var opening: Task<Void, Never>?
    private var lockFD: Int32 = -1
    private var closing = false
    private var interrupted = false
    private var captions = LiveCaptions()
    private var lastFolder: URL?

    func start(_ request: String, id: Int32, callback: @escaping Callback) {
        guard self.callback == nil else { return }
        self.callback = callback
        self.token = id
        interrupted = false
        captions = LiveCaptions()
        lastFolder = nil
        opening = Task {
            defer { opening = nil }
            do {
                try Task.checkCancellation()
                let choice = try JSONDecoder().decode(Selection.self, from: Data(request.utf8))
                try await begin(choice)
            } catch is CancellationError {
                finish("cancelled", "Recording cancelled.")
            } catch Preview.SelectionError.unavailable {
                finish("failed", "Choose the screen, window or app again before recording.")
            } catch {
                let denied = MacCapture().permissionDenied(error)
                finish("failed", denied ? "Allow screen and system audio recording for Notchscribe Desktop in System Settings." :
                    "Could not start recording. " + error.localizedDescription)
            }
        }
    }

    private func begin(_ choice: Selection) async throws {
        let args = CommandLine.arguments
        let test = args.firstIndex(of: "--test-record")
        let root = DesktopMeetings.root
        let input: TestAudio?
        if let index = test {
            guard index + 1 < args.count, choice.source.hasPrefix("self:") else {
                throw Preview.SelectionError.unavailable
            }
            let fixture = URL(fileURLWithPath: args[index + 1])
            input = try TestAudio(speech: choice.locale == "off" ? nil : fixture.appendingPathComponent("speech.wav"))
        } else {
            input = nil
            guard !choice.source.hasPrefix("self:") else { throw Preview.SelectionError.unavailable }
            guard !FileManager.default.fileExists(atPath: CurrentRecording.url.path) else {
                finish("failed", "A recording is already open in notchscribe.")
                return
            }
        }

        let filter = choice.source == "audio" ? nil : try await Preview.filter(for: choice.source)
        try Task.checkCancellation()
        let source = choice.kind(filter)
        let mic = choice.mic.isEmpty ? nil : choice.mic
        if test == nil {
            guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else {
                finish("failed", "Open the Notchscribe Desktop app bundle to record.")
                return
            }
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            try Task.checkCancellation()
            guard allowed else {
                finish("failed", "Allow microphone access for Notchscribe Desktop in System Settings.")
                return
            }
            let device = mic.map { AVCaptureDevice(uniqueID: $0) } ?? AVCaptureDevice.default(for: .audio)
            guard device?.hasMediaType(.audio) == true else {
                finish("failed", "The microphone is unavailable. Select another input.")
                return
            }
        }
        // A second preview process must not replace the first one's tracking file.
        // The OS releases this lock even when a preview crashes.
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        lockFD = Darwin.open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard lockFD >= 0, flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
            finish("failed", "Unable to lock the recording folder. Check access and other open recordings.")
            return
        }
        let capture = RecordingSession<CGImage>(
            service: MacCapture(filter: filter, audioInput: input),
            trackingURL: root.appendingPathComponent(".current.json"),
            trash: { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) })
        session = capture
        var preset = Preset.localRecording(source: source, microphone: mic)
        preset.recognizeVoices = test == nil && choice.recognize == true
        // Match the recorder under the same name as the Mac library, never under a shared "You" alias.
        let owner = preset.recognizeVoices == true ? SharedSettings.load().name : "You"
        let recorder = try await capture.start(in: root, at: Date(), preset: preset, recorderName: owner) { recorder in
            self.connect(recorder)
            return try await recorder.start(localeID: choice.locale) { [weak self, weak recorder] text, speaker, final in
                guard let self, let recorder, self.session?.recorder === recorder else { return }
                self.caption(text, speaker, final, recorder)
            }
        }
        setRecordingIndicator(true)
        event("started", recorder.package.folder.path)
        if interrupted { event("interrupted") }
    }

    private func connect(_ recorder: Recorder) {
        let id = token
        recorder.onStop = { [weak self] _ in
            Task { @MainActor in
                guard let self, self.token == id, !self.closing else { return }
                self.interrupted = true
                if self.session?.recorder != nil { self.event("interrupted") }
            }
        }
        recorder.onWarning = { [weak self] message in
            Task { @MainActor in
                if self?.token == id { self?.event("warning", message) }
            }
        }
        recorder.onLevels = { [weak self] mic, call in
            Task { @MainActor in
                guard let self, self.token == id, !self.closing else { return }
                self.send(2, Data([UInt8(clamping: Int(mic * 100)), UInt8(clamping: Int(call * 100))]))
            }
        }
        recorder.onPreview = { [weak self] image in
            let bytes = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.78])
            Task { @MainActor in
                guard let self, self.token == id, !self.closing, let bytes else { return }
                self.send(1, bytes)
            }
        }
        recorder.onSample = { [weak self] sample in
            Task { @MainActor in
                guard let self, self.token == id else { return }
                self.captions.observe(sample, recorder: "You")
            }
        }
    }

    private func caption(_ raw: String, _ speaker: String, _ final: Bool, _ recorder: Recorder) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let time = recorder.elapsed
        if final {
            do {
                try MeetingPackage.append(CaptionLine(time: time, speaker: speaker, text: text), to: recorder.package.captionsURL)
            } catch { event("warning", "Could not save live captions.") }
        }
        captions.receive(text, from: speaker, isFinal: final, at: time, recorder: "You")
        let rows = captions.lines.map { CaptionLine(time: floor($0.start), speaker: $0.name ?? $0.speaker, text: $0.text) }
        if let bytes = try? JSONEncoder().encode(rows) { send(3, bytes) }
    }

    private func changeInput(_ request: String, recorder: Recorder) async {
        let testing = CommandLine.arguments.contains("--test-record")
        do {
            let choice = try JSONDecoder().decode(Selection.self, from: Data(request.utf8))
            guard choice.source.hasPrefix("self:") == testing else { throw Preview.SelectionError.unavailable }
            let mic = choice.mic.isEmpty ? nil : choice.mic
            if !testing, let mic, AVCaptureDevice(uniqueID: mic)?.hasMediaType(.audio) != true {
                throw Preview.SelectionError.unavailable
            }
            let filter = try await Preview.filter(for: choice.source)
            guard !closing, session?.recorder === recorder else { return }
            let input = CaptureInput(source: choice.kind(filter), microphoneID: mic)
            try await MacCapture.switchSource(recorder, input: input, filter: filter)
            guard !closing, session?.recorder === recorder else { return }
            event("changed")
            do {
                var info = try recorder.package.readInfo()
                info.source = input.source.rawValue
                try recorder.package.writeInfo(info)
            }
            catch { event("warning", "Changed source. Could not update recording metadata.") }
        } catch {
            if !closing, session?.recorder === recorder {
                event("changeFailed", "Could not switch. The previous source is still selected.")
            }
        }
    }

    func command(_ action: String, value: String) {
        if action == "cancel" {
            opening?.cancel()
            return
        }
        if action == "reveal" {
            if let lastFolder { NSWorkspace.shared.open(lastFolder) }
            return
        }
        guard !closing, let session, let recorder = session.recorder else { return }
        switch action {
        case "change": Task { await changeInput(value, recorder: recorder) }
        case "mute": session.setMicrophone(off: value == "true")
        case "mark": recorder.mark(note: value.isEmpty ? nil : value)
        case "stop", "discard":
            closing = true
            let folder = recorder.package.folder
            Task {
                await session.close()
                if action == "discard" {
                    do {
                        try FileManager.default.trashItem(at: folder, resultingItemURL: nil)
                        finish("discarded", "Recording moved to the Trash.")
                        return
                    } catch {
                        lastFolder = folder
                        finish("partial", "Could not move the recording to the Trash. The folder is still on disk.")
                        return
                    }
                }
                lastFolder = folder
                var points = NotePoints(folder: folder)
                points.text = value
                var warnings: [String] = []
                if interrupted { warnings.append("Capture interrupted.") }
                do { try points.save(for: folder) } catch { warnings.append("Could not save note points.") }
                let package = recorder.package
                for (file, label) in [(package.micURL, "Microphone"), (package.callURL, "Call")] {
                    if (try? AVAudioFile(forReading: file).length) ?? 0 == 0 { warnings.append(label + " audio missing.") }
                }
                if let info = try? package.readInfo(), info.source != "audio",
                   !FileManager.default.fileExists(atPath: package.framesURL.path) {
                    warnings.append("No screenshots saved.")
                }
                if warnings.isEmpty { finish("saved", "Saved · " + folder.lastPathComponent) }
                else { finish("partial", warnings.joined(separator: " ")) }
            }
        default: break
        }
    }

    private func send(_ kind: Int32, _ data: Data) {
        data.withUnsafeBytes { callback?(kind, token, $0.baseAddress, Int32($0.count)) }
    }

    private func event(_ state: String, _ message: String = "") {
        if let data = try? JSONEncoder().encode(["state": state, "message": message]) { send(0, data) }
    }

    private func finish(_ state: String, _ message: String) {
        if lockFD >= 0 { Darwin.close(lockFD); lockFD = -1 }
        setRecordingIndicator(false)
        event(state, message)
        session = nil
        callback = nil
        closing = false
        captions = LiveCaptions()
    }
}

@_cdecl("studio_record_start") @MainActor
public func recordStart(_ callback: @convention(c) (Int32, Int32, UnsafeRawPointer?, Int32) -> Void,
                        _ id: Int32, _ request: UnsafePointer<CChar>) {
    DesktopRecording.shared.start(String(cString: request), id: id, callback: callback)
}

@_cdecl("studio_record_command") @MainActor
public func recordCommand(_ action: UnsafePointer<CChar>, _ value: UnsafePointer<CChar>) {
    DesktopRecording.shared.command(String(cString: action), value: String(cString: value))
}
