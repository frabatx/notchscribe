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
        if let root = DesktopConfiguration.load().recordings, root.hasPrefix("/") {
            return URL(fileURLWithPath: root, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Notchscribe Desktop")
    }
}

@MainActor private var endWatch = CallEndWatch()

@MainActor @_cdecl("studio_call_ended")
public func recordingCallEnded(_ reset: Int32) -> Int32 {
    if reset != 0 { endWatch = CallEndWatch(); return 0 }
    return endWatch.update(MacDevices().appsUsingMicrophone(), at: Date()) ? 1 : 0
}

// Match the desktop reserve for finalizing audio headers and metadata.
private let minimumRecordingBytes: Int64 = 64 * 1024 * 1024

@_cdecl("studio_record_space")
public func recordingSpace() -> Int64 {
    var url = DesktopMeetings.root
    while !FileManager.default.fileExists(atPath: url.path), url.path != "/" {
        url.deleteLastPathComponent()
    }
    return freeDiskSpace(at: url) ?? -1
}

private struct Selection: Decodable {
    let source: String
    let mic: String
    let locale: String
    let recognize: Bool?
    let presetName: String?
    let headphones: Bool?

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
    private var capture: MacCapture?
    private var input = CaptureInput(source: .audio)
    private var locale = "off"
    private var muted = false
    private var switching = false
    private var interruption: String?
    private weak var connected: Recorder?
    private var earlyStop: Error?
    private var captions = LiveCaptions()
    private var lastFolder: URL?

    func start(_ request: String, id: Int32, callback: @escaping Callback) {
        guard self.callback == nil else { return }
        self.callback = callback
        self.token = id
        interruption = nil
        earlyStop = nil
        muted = false
        switching = false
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
        let adapter = MacCapture(filter: filter, audioInput: input)
        self.capture = adapter
        self.locale = choice.locale
        let capture = RecordingSession<CGImage>(
            service: adapter,
            trackingURL: root.appendingPathComponent(".current.json"),
            trash: { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) })
        session = capture
        var preset = Preset.localRecording(source: source, microphone: mic)
        if let name = choice.presetName { preset.name = name }
        if let headphones = choice.headphones { preset.headphones = headphones }
        preset.recognizeVoices = test == nil && choice.recognize == true
        // Match the recorder under the same name as the Mac library, never under a shared "You" alias.
        let owner = preset.recognizeVoices == true ? DesktopConfiguration.load().shared.name : "You"
        self.input = preset.captureInput
        let recorder = try await capture.start(in: root, at: Date(), preset: preset, recorderName: owner, open: open)
        event("started", recorder.package.folder.path)
        handleEarlyStop()
    }

    private func open(_ recorder: Recorder) async throws -> WindowsSeen {
        if let mic = input.microphoneID, AVCaptureDevice(uniqueID: mic)?.hasMediaType(.audio) != true {
            throw Preview.SelectionError.unavailable
        }
        connected = recorder
        connect(recorder)
        return try await recorder.start(localeID: locale) { [weak self, weak recorder] text, speaker, final in
            guard let self, let recorder, self.session?.recorder === recorder else { return }
            self.caption(text, speaker, final, recorder)
        }
    }

    // ScreenCaptureKit may stop even before startCapture() returns.
    private func handleEarlyStop() {
        guard let error = earlyStop else { return }
        earlyStop = nil
        interrupted(error)
    }

    private func interrupted(_ error: Error) {
        guard !closing, let session, let capture, let old = session.recorder else { return }
        let byUser = capture.stoppedByUser(error)
        let systemStop = (error as? SCStreamError)?.code == .systemStoppedStream
        let free = freeDiskSpace(at: old.package.folder)
        let low = free.map { $0 < lowDiskSpace } == true
        let reason = byUser ? "Stopped from the macOS sharing menu." :
            systemStop ? "macOS stopped capture." : "Capture interrupted."
        let detail = reason + (low ? " Disk space is low." : "")
        interruption = detail
        AppLog.write("capture interrupted, code \((error as NSError).code), low space \(low)")
        // Do not reopen a revoked permission, a stopped picker grant or an ambiguous switch.
        guard systemStop, !byUser, !switching, (free ?? .max) >= minimumRecordingBytes else {
            event("interrupted", detail)
            return
        }
        if let active = old.microphoneInUse {
            input = CaptureInput(source: input.source, microphoneID: active)
        }
        let retry = session.recover(byUser: byUser, reason: detail, input: { (self.input, self.muted) },
            open: { next in
                guard !self.closing, (freeDiskSpace(at: next.package.folder) ?? .max) >= minimumRecordingBytes
                else { throw CocoaError(.fileWriteOutOfSpace) }
                return try await self.open(next)
            }, completed: { [self] outcome in
                guard !closing else { return }
                switch outcome {
                case .success(let piece):
                    let gap = max(0, Int((piece.start - piece.stoppedAt).rounded()))
                    interruption = nil
                    event("resumed", "Recording resumed in the same meeting. Gap of about \(gap) s.")
                    AppLog.write("capture resumed, part \(piece.part), gap \(gap) s")
                    // RecordingSession releases the previous recovery task after this callback.
                    if earlyStop != nil { Task { @MainActor in self.handleEarlyStop() } }
                case .failure:
                    AppLog.write("capture could not resume")
                    event("interrupted", detail + " Could not resume.")
                }
            })
        if retry { event("recovering", detail + " Trying to resume in 2 seconds…") }
        else { event("interrupted", detail + " Automatic retry limit reached.") }
    }

    private func connect(_ recorder: Recorder) {
        let id = token
        recorder.onStop = { [weak self, weak recorder] error in
            Task { @MainActor in
                guard let self, let recorder, self.token == id, !self.closing, self.connected === recorder else { return }
                if self.session?.recorder !== recorder { self.earlyStop = error }
                else { self.interrupted(error) }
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
        guard let capture, session?.resuming == false, !switching, !closing else {
            event("changeFailed", "Wait for recording to resume.")
            return
        }
        switching = true
        defer { switching = false }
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
            try await capture.switchSource(recorder, input: input, filter: filter)
            guard !closing, session?.recorder === recorder else { return }
            self.input = input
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
        // Exercise the real stop callback with synthetic inputs, never a user's session.
        if action == "testInterruption", CommandLine.arguments.contains("--test-record") {
            let code: SCStreamError.Code = value == "user" ? .userStopped : .systemStoppedStream
            recorder.onStop?(NSError(domain: SCStreamErrorDomain, code: code.rawValue))
            return
        }
        switch action {
        case "change": Task { await changeInput(value, recorder: recorder) }
        case "mute":
            muted = value == "true"
            session.setMicrophone(off: muted)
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
                if let interruption { warnings.append(interruption) }
                let package = recorder.package
                if session.part > 1 {
                    do {
                        let count = try await joinRecordingParts(package)
                        guard count == session.part else { throw CocoaError(.fileReadCorruptFile) }
                        AppLog.write("joined \(count) recording parts")
                    } catch {
                        try? points.save(for: folder)
                        finish("partial", "Could not join the recording. Keep the separate audio files for recovery.")
                        return
                    }
                }
                do { try points.save(for: folder) } catch { warnings.append("Could not save note points.") }
                var readable = false
                for (file, label) in [(package.micURL, "Microphone"), (package.callURL, "Call")] {
                    if (try? AVAudioFile(forReading: file).length) ?? 0 > 0 { readable = true }
                    else { warnings.append(label + " audio missing.") }
                }
                if let info = try? package.readInfo(), info.source != "audio",
                   !FileManager.default.fileExists(atPath: package.framesURL.path) {
                    warnings.append("No screenshots saved.")
                }
                if warnings.isEmpty {
                    finish("saved", session.part > 1 ? "Saved · Joined \(session.part) parts with gaps marked." :
                        "Saved · " + folder.lastPathComponent)
                } else {
                    finish(readable ? "recoverable" : "partial", warnings.joined(separator: " "))
                }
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
        event(state, message)
        session = nil
        capture = nil
        connected = nil
        earlyStop = nil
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
