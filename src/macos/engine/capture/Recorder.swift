import AVFoundation
import EngineCore
import os
import ScreenCaptureKit
import VideoToolbox

enum RecorderError: LocalizedError {
    case noDisplay
    case teamsNotRunning
    case appNotRunning(String)
    case windowGone(String)

    var errorDescription: String? {
        switch self {
        case .noDisplay: return "No screen to record"
        case .teamsNotRunning: return "Teams isn't open: open the call or choose another source"
        case .appNotRunning(let app): return "\(app) has no open windows: choose another source"
        case .windowGone(let title): return "The window “\(title)” is gone: choose the source again"
        }
    }
}

/// Records a meeting package with ScreenCaptureKit: the microphone and the app audio on two separate
/// tracks, a screenshot whenever the screen changes, and who Teams or Meet shows as speaking every 2 seconds.
///
/// No speech model runs here: the recording stays light, and the engine does the heavy work afterwards.
final class Recorder: NSObject, MeetingRecorder, SCStreamOutput, SCStreamDelegate {
    let package: MeetingPackage
    /// What is being recorded now: it changes when the source or the microphone is switched while recording
    private(set) var preset: CaptureInput
    /// The microphone actually being recorded (the chosen one, or the default when it is not connected)
    private(set) var microphoneInUse: String?
    /// macOS stopped the capture (a full disk being cleaned, the user from the system indicator…)
    var onStop: ((Error) -> Void)?
    /// Something is going wrong while recording (e.g. the microphone is not being saved): shown in the panel
    var onWarning: ((String) -> Void)?
    /// Teams: the call's window, looked for again during the call, changed (for meeting.json)
    var onWindows: ((WindowsSeen) -> Void)?
    /// Each name the call shows as speaking (for the call card)
    var onSpeaker: ((String) -> Void)?
    /// Every look at who the call shows as speaking, also when nobody (for the names in the live captions)
    var onSample: ((SpeakingSample) -> Void)?
    /// The last picture recorded, small, for the panel's preview
    var onPreview: ((CGImage) -> Void)?
    /// How loud the microphone and the call are (0…1), ten times a second, for the panel's meters
    var onLevels: ((_ microphone: Float, _ call: Float) -> Void)?
    /// Live captions in the panel: each track also goes to an on-device recognizer while it is recorded
    @MainActor private let captions = CaptionSession()
    var micCaptioner: LiveCaptioner?
    var callCaptioner: LiveCaptioner?

    private let queue = DispatchQueue(label: "notchscribe.capture")
    /// Screenshots on their own queue: reading who speaks can take half a second on a new layout,
    /// and the audio must never wait for it
    private let screenQueue = DispatchQueue(label: "notchscribe.screen")
    private let selectedFilter: SCContentFilter?
    private let audioInput: MacAudioInput?
    private var stream: SCStream?
    @MainActor private let changes = CaptureQueue()
    /// Teams: the call's sound comes from a capture of its own, of all of Teams. The picture's filter leaves out
    /// Teams' other windows, and with windows left out ScreenCaptureKit sends no sound at all (seen on 14/12/2026).
    private var audioStream: SCStream?
    /// The Teams processes the sound capture listens to: a new look changes it only if they changed
    private var audioShape: [Int32] = []
    /// The sound capture could not start: said once, tried again at every new look for the call
    private var audioWarned = false
    /// macOS stopping one capture is told once: with two captures, the second stop must not stop the next piece
    private let stopTold = OSAllocatedUnfairLock(initialState: false)
    private var startTime = CMTime.invalid
    private var micWriter: TrackWriter?
    /// Turned off by the recorder: silence goes into mic.m4a (read and written on `queue`)
    private var microphoneOff = false
    private var callWriter: TrackWriter?
    private var lastThumbnail: [UInt8]?
    /// The main actor selects a source. The next frame on the screen queue
    /// starts with an empty thumbnail and speaker, even after a quick switch back.
    private let screenSelection = OSAllocatedUnfairLock(initialState: (enabled: true, changed: false))
    /// Microphone buffers since the start or the last microphone switch (on `queue`)
    private var microphoneBuffers = 0
    /// The call's sound buffers received so far: the app looks every few seconds whether they keep coming
    private let callBuffers = OSAllocatedUnfairLock(initialState: 0)
    var callBuffersReceived: Int { callBuffers.withLock { $0 } }
    /// The loudest piece of each track since the last report to the panel (on `queue`)
    private var levels: (microphone: Float, call: Float, since: Double) = (0, 0, 0)
    private var speakers = SpeakerReader()
    private var speaker: (name: String?, at: Double)?
    @MainActor private var sampler: DispatchSourceTimer?
    private var microphoneCheck: DispatchWorkItem?
    /// Frames received by status (complete, idle, blank…) and screenshots kept: logged at the end
    private var frameStats: [String: Int] = [:]
    /// Tracks already reported as not being saved, so the warning comes once
    private var lostTracks = Set<String>()

    /// The piece of the recording this capture writes (1, or 2, 3… after macOS stopped the one before), and where
    /// it starts in seconds from the start of the recording: the times of frames, speakers and marks go on from there.
    let part: Int
    private let startOffset: Double
    private var stopped = false
    /// The size of the picture asked to ScreenCaptureKit
    private var size = CGSize.zero
    /// What the Teams filter shows now (screen, call window, windows left out): a new look changes it only if different
    private var shape: [UInt32] = []
    private var callWindowID: UInt32?
    private var callLogged = false
    /// Looks again for the call's window every 10 seconds while recording Teams
    private var follower: Task<Void, Never>?

    /// `microphoneOff`: the recorder had muted the microphone in the piece before (a capture started again after
    /// macOS stopped it stays muted; the switch is already in muted.jsonl)
    @MainActor init(package: MeetingPackage, preset: CaptureInput, part: Int = 1, startOffset: Double = 0,
                    microphoneOff: Bool = false, selectedFilter: SCContentFilter? = nil, audioInput: MacAudioInput? = nil) {
        self.selectedFilter = selectedFilter
        self.audioInput = audioInput
        self.package = package
        self.preset = preset
        self.part = part
        self.startOffset = startOffset
        self.microphoneOff = microphoneOff
    }

    private var micURL: URL { package.micURL(part: part) }
    private var callURL: URL { package.callURL(part: part) }

    /// What a preset captures: the content filter, the titles of the recorded app's windows (the meeting name, in
    /// Teams) and the size of the picture. The panel's preview uses it too, so it shows what will be recorded.
    struct Target {
        let filter: SCContentFilter
        let titles: [String]
        let size: CGSize
        /// The recorded app (Teams, Chrome…) when none of its windows is on screen: the picture stays empty
        var hiddenApp: String?
        /// Teams: the window recorded as the call's and why it was chosen; nil when none looks like a call (all of
        /// Teams is recorded, as before)
        var callWindow: (window: SCWindow, why: String)?
        /// Teams: screen, call window and the windows left out, to tell whether a new look changes the filter
        var shape: [UInt32] = []
    }

    /// The Teams windows that count: real ones (a hidden helper's tiny window does not), with a title.
    private static func teamsWindows(_ windows: [SCWindow]) -> [TeamsWindow] {
        windows.filter { $0.windowLayer == 0 && $0.frame.width >= 100 && $0.frame.height >= 100 }
            .map { TeamsWindow(id: $0.windowID, title: $0.title ?? "", onScreen: $0.isOnScreen) }
    }

    /// `showingLeave`: the Teams windows where the red button to leave the call was seen (see `resolvedTarget`).
    static func target(for preset: CaptureInput, in content: SCShareableContent, showingLeave: Set<UInt32> = []) throws -> Target {
        let mainDisplay = content.displays.first { $0.displayID == CGMainDisplayID() } ?? content.displays.first
        guard var display = mainDisplay else { throw RecorderError.noDisplay }
        let ownApp = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        func screen(of window: SCWindow) -> SCDisplay? {
            content.displays.first { $0.frame.contains(CGPoint(x: window.frame.midX, y: window.frame.midY)) }
        }

        /// An app and its helper processes (the call audio may come from a helper), with their windows
        func appWindows(_ isPart: (String) -> Bool) -> (apps: [SCRunningApplication], windows: [SCWindow])? {
            let apps = content.applications.filter { isPart($0.bundleIdentifier) }
            guard !apps.isEmpty else { return nil }
            let pids = Set(apps.map(\.processID))
            return (apps, content.windows.filter { pids.contains($0.owningApplication?.processID ?? -1) })
        }

        /// All the windows of an app, on the screen showing the largest of them
        func appFilter(_ isPart: (String) -> Bool) -> (SCContentFilter, [SCWindow], String?)? {
            guard let (apps, windows) = appWindows(isPart) else { return nil }
            // Real windows only: a hidden helper's tiny window does not count
            let shown = windows.filter { $0.isOnScreen && $0.windowLayer == 0 && $0.frame.width >= 100 && $0.frame.height >= 100 }
            if let largest = shown.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }),
               let screen = screen(of: largest) {
                display = screen
            }
            let name = apps.min { $0.applicationName.count < $1.applicationName.count }?.applicationName
            return (SCContentFilter(display: display, including: apps, exceptingWindows: []), windows, shown.isEmpty ? name : nil)
        }

        switch preset.source {
        case .teams:
            guard let (apps, windows) = appWindows(CallApps.isTeams) else {
                throw RecorderError.teamsNotRunning
            }
            let titles = windows.compactMap(\.title).filter { !$0.isEmpty && $0 != "Microsoft Teams" }
            // Only the call's window, on its screen: Teams' other windows (the chat, a call already ended) are left
            // out, the audio is still all of Teams'
            if let pick = teamsCallWindow(teamsWindows(windows), showingLeave: showingLeave),
               let call = windows.first(where: { $0.windowID == pick.window.id }) {
                if let screen = screen(of: call) { display = screen }
                let others = windows.filter { $0.windowID != call.windowID }
                let title = call.title ?? ""
                return Target(
                    filter: SCContentFilter(display: display, including: apps, exceptingWindows: others),
                    titles: [title] + titles.filter { $0 != title }, size: CGSize(width: display.width, height: display.height),
                    hiddenApp: call.isOnScreen ? nil : "Teams", callWindow: (call, pick.why),
                    shape: [display.displayID, call.windowID] + others.map(\.windowID).sorted())
            }
            guard let (filter, _, hidden) = appFilter(CallApps.isTeams) else {
                throw RecorderError.teamsNotRunning
            }
            return Target(
                filter: filter, titles: titles, size: CGSize(width: display.width, height: display.height),
                hiddenApp: hidden.map { _ in "Teams" }, shape: [display.displayID])
        case .app:
            let bundle = preset.appID ?? ""
            guard let (filter, windows, hidden) = appFilter({ $0 == bundle || $0.hasPrefix(bundle + ".") }) else {
                throw RecorderError.appNotRunning(bundle)
            }
            let titles = windows.compactMap(\.title).filter { !$0.isEmpty }
            return Target(
                filter: filter, titles: titles, size: CGSize(width: display.width, height: display.height), hiddenApp: hidden)
        case .window:
            let title = preset.windowTitle ?? ""
            guard let window = content.windows.first(where: {
                $0.owningApplication?.bundleIdentifier == preset.appID && $0.title == title
            }) else { throw RecorderError.windowGone(title) }
            // Only this window, even when covered by others; the audio is its app's
            return Target(filter: SCContentFilter(desktopIndependentWindow: window), titles: [title], size: window.frame.size)
        case .display, .audio:
            if let id = preset.displayID, let chosen = content.displays.first(where: { $0.displayID == id }) { display = chosen }
            return Target(
                filter: SCContentFilter(display: display, excludingApplications: ownApp, exceptingWindows: []),
                titles: [], size: CGSize(width: display.width, height: display.height))
        }
    }

    /// `target`, after looking for the red button to leave the call in the Teams windows that could all be the call
    /// (a meeting window left from a call already ended, a chat popped out).
    static func resolvedTarget(for preset: CaptureInput, in content: SCShareableContent) async throws -> Target {
        guard preset.source == .teams else { return try target(for: preset, in: content) }
        let windows = content.windows.filter { $0.owningApplication.map { CallApps.isTeams($0.bundleIdentifier) } == true }
        let candidates = teamsCallCandidates(teamsWindows(windows))
        guard candidates.count > 1 else { return try target(for: preset, in: content) }
        var leaving = Set<UInt32>()
        for candidate in candidates {
            if let window = windows.first(where: { $0.windowID == candidate.id }), await showsLeaveButton(window) {
                leaving.insert(candidate.id)
            }
        }
        return try target(for: preset, in: content, showingLeave: leaving)
    }

    /// A small picture of the corner where Teams puts the red button to leave the call (the window alone, even when
    /// covered by others).
    private static func showsLeaveButton(_ window: SCWindow) async -> Bool {
        let area = leaveButtonArea(windowSize: window.frame.size)
        let config = SCStreamConfiguration()
        config.sourceRect = area
        config.width = max(1, Int(area.width * 2))
        config.height = max(1, Int(area.height * 2))
        config.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config),
              let bitmap = RGBAImage(image)
        else { return false }
        return EngineCore.showsLeaveButton(bitmap, scale: 2)
    }

    static func configuration(for preset: CaptureInput, size: CGSize) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        let width = min(size.width * 2, 2560)
        config.width = Int(width)
        config.height = Int(width * size.height / max(size.width, 1))
        config.minimumFrameInterval = CMTime(value: 2, timescale: 1)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        config.queueDepth = 3
        // Teams: the call's sound comes from the capture of its own (`audioTarget`)
        config.capturesAudio = !hasOwnAudio(preset)
        config.sampleRate = 48_000
        config.channelCount = 2
        config.excludesCurrentProcessAudio = true
        config.captureMicrophone = true
        if let microphone = effectiveMicrophoneID(preset.microphoneID) { config.microphoneCaptureDeviceID = microphone }
        if preset.source == .audio {
            // ScreenCaptureKit always sends video: keep it tiny and rare
            config.width = 64
            config.height = 64
            config.minimumFrameInterval = CMTime(value: 10, timescale: 1)
        }
        return config
    }

    /// Whether the call's sound has a capture of its own, apart from the picture's.
    static func hasOwnAudio(_ preset: CaptureInput) -> Bool { preset.source == .teams }

    /// Teams: the capture of the call's sound, all of Teams with no window left out (as recorded until 4/12/2026),
    /// and the processes it listens to.
    static func audioTarget(for preset: CaptureInput, in content: SCShareableContent) -> (filter: SCContentFilter, shape: [Int32])? {
        guard hasOwnAudio(preset) else { return nil }
        let apps = content.applications.filter { CallApps.isTeams($0.bundleIdentifier) }
        let display = content.displays.first { $0.displayID == CGMainDisplayID() } ?? content.displays.first
        guard !apps.isEmpty, let display else { return nil }
        return (SCContentFilter(display: display, including: apps, exceptingWindows: []), apps.map(\.processID).sorted())
    }

    /// Only sound: ScreenCaptureKit always sends video as well, kept tiny and rare (and not asked for).
    static func audioConfiguration() -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = 64
        config.height = 64
        config.minimumFrameInterval = CMTime(value: 10, timescale: 1)
        config.showsCursor = false
        config.queueDepth = 3
        config.capturesAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        config.excludesCurrentProcessAudio = true
        return config
    }

    /// Starts the capture of the call's sound, or points it at Teams' processes of now. A failure is said in the
    /// panel: the picture and the microphone go on anyway.
    @MainActor private func followAudio(_ audio: (filter: SCContentFilter, shape: [Int32])) async {
        if let audioStream {
            guard audio.shape != audioShape else { return }
            do {
                try await audioStream.updateContentFilter(audio.filter)
                audioShape = audio.shape
            } catch {
                AppLog.write("can't follow Teams' sound: \(error.localizedDescription)")
            }
            return
        }
        let capture = SCStream(filter: audio.filter, configuration: Self.audioConfiguration(), delegate: self)
        do {
            try capture.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            try await capture.startCapture()
        } catch {
            AppLog.write("can't capture Teams' sound: \(error.localizedDescription)")
            if !audioWarned {
                audioWarned = true
                onWarning?("The call's audio isn't being saved: \(error.localizedDescription)")
            }
            return
        }
        // Stopped, or switched to another source, meanwhile: this capture must not stay on
        guard !stopped, Self.hasOwnAudio(preset) else {
            try? await capture.stopCapture()
            return
        }
        audioStream = capture
        audioShape = audio.shape
    }

    /// Back to the sound in the picture's capture (another source than Teams): this one stops first, so the two never
    /// write the same track at the same time.
    @MainActor private func stopAudio() async {
        guard let audioStream else { return }
        self.audioStream = nil
        audioShape = []
        try? await audioStream.stopCapture()
    }

    @MainActor func startCaptions(
        localeID: String, receive: @escaping @MainActor (String, String, Bool) -> Void
    ) async {
        await captions.start(for: self, localeID: localeID, receive: receive)
    }

    /// Starts capturing; returns the titles of the recorded app's windows (the meeting name, in Teams).
    @MainActor func start() async throws -> WindowsSeen {
        let target: Target
        var separateAudio: (filter: SCContentFilter, shape: [Int32])?
        if let selectedFilter {
            // Keep the exact picker grant. Never substitute a different display, app or window.
            target = Target(filter: selectedFilter, titles: [], size: selectedFilter.contentRect.size)
        } else {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            target = try await Self.resolvedTarget(for: preset, in: content)
            separateAudio = Self.audioTarget(for: preset, in: content)
        }
        let config = streamConfiguration(preset, size: target.size)
        let stream = SCStream(filter: target.filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: screenQueue)
        if config.capturesAudio || separateAudio != nil { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        if config.captureMicrophone { try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }
        try FileManager.default.createDirectory(at: package.framesFolder, withIntermediateDirectories: true)
        startTime = CMClockGetTime(CMClockGetHostTimeClock())
        screenSelection.withLock { $0.enabled = preset.source != .audio }
        microphoneInUse = effectiveMicrophoneID(preset.microphoneID)
        try await stream.startCapture()
        self.stream = stream
        audioInput?.start(on: queue) { [weak self] buffer, type in self?.receive(buffer, of: type) }
        if let separateAudio { await followAudio(separateAudio) }
        if preset.source != .audio { startSampler() }
        checkMicrophone(after: 10)
        defer { followCallWindow() }
        return took(target)
    }

    /// Another source or microphone while recording, without stopping: the tracks go on in the same files.
    /// Returns the titles of the new source's windows.
    @MainActor func switchTo(_ preset: CaptureInput) async throws -> WindowsSeen {
        try await changes.perform { [self] in try await applySource(preset) }
    }

    @MainActor func switchTo(_ preset: CaptureInput, using filter: SCContentFilter) async throws -> WindowsSeen {
        try await changes.perform { [self] in try await applySource(preset, using: filter) }
    }

    private func streamConfiguration(_ input: CaptureInput, size: CGSize) -> SCStreamConfiguration {
        let config = Self.configuration(for: input, size: size)
        if audioInput != nil {
            config.captureMicrophone = false
            config.capturesAudio = false
        }
        return config
    }

    @MainActor private func applySource(_ preset: CaptureInput, using filter: SCContentFilter? = nil) async throws -> WindowsSeen {
        guard let stream, !stopped else { throw CancellationError() }
        let microphone = effectiveMicrophoneID(preset.microphoneID)
        let newMicrophone = microphone != microphoneInUse
        let target: Target
        var audio: (filter: SCContentFilter, shape: [Int32])?
        if let filter {
            target = Target(filter: filter, titles: [], size: filter.contentRect.size)
            // Change the capture boundary last. A rejected filter must leave the previous source active.
            let previous = streamConfiguration(self.preset, size: size)
            // Audio-only still needs a tiny display stream. Block screenshots before
            // changing the filter so even its first buffer cannot enter the meeting.
            let wasEnabled = screenSelection.withLock { state in
                let enabled = state.enabled
                state.enabled = false
                return enabled
            }
            do {
                try await stream.updateConfiguration(streamConfiguration(preset, size: target.size))
                try await stream.updateContentFilter(filter)
            } catch {
                do {
                    try await stream.updateConfiguration(previous)
                    screenSelection.withLock { $0 = (wasEnabled, true) }
                } catch { onStop?(error) }
                throw error
            }
        } else {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            target = try await Self.resolvedTarget(for: preset, in: content)
            // Stop the separate Teams audio stream before returning to audio from the screen stream.
            audio = Self.audioTarget(for: preset, in: content)
            if audio == nil { await stopAudio() }
            try await stream.updateContentFilter(target.filter)
            try await stream.updateConfiguration(streamConfiguration(preset, size: target.size))
        }
        // followAudio checks the active source after awaiting startCapture.
        // Publish the applied source first, including on the very first switch into Teams.
        self.preset = preset
        microphoneInUse = microphone
        if let audio { await followAudio(audio) }
        let screen = preset.source != .audio
        screenSelection.withLock { $0 = (screen, true) }
        if screen && sampler == nil { startSampler() }
        if newMicrophone {
            // Whether the new microphone sends anything is checked again, with its own warning
            queue.sync {
                lostTracks.remove("The microphone")
                microphoneBuffers = 0
            }
            checkMicrophone(after: 8)
        }
        defer { followCallWindow() }
        return took(target)
    }

    /// The target is what is being recorded now: remembered, logged when the call's window changes, followed.
    private func took(_ target: Target) -> WindowsSeen {
        size = target.size
        shape = target.shape
        let call = target.callWindow
        if preset.source == .teams, !callLogged || call?.window.windowID != callWindowID {
            callLogged = true
            AppLog.write(call.map { "call window: \($0.window.title ?? "untitled") (\($0.why))" }
                ?? "no Teams window looks like the call: recording all Teams windows")
        }
        callWindowID = call?.window.windowID
        return WindowsSeen(titles: target.titles, callWindow: call?.window.title)
    }

    /// Teams opens and closes windows during a call (a chat popped out, the compact view, the call moved to another
    /// screen): every 10 seconds the call's window is looked for again, and the recording follows it.
    @MainActor private func followCallWindow() {
        follower?.cancel()
        follower = nil
        guard !stopped, preset.source == .teams else { return }
        follower = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard !Task.isCancelled, let self else { return }
                try? await self.changes.perform { await self.lookAgainForTheCall() }
            }
        }
    }

    @MainActor private func lookAgainForTheCall() async {
        let preset = preset
        guard preset.source == .teams, !stopped, let stream,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        else { return }
        // The sound follows Teams' processes (one started or closed during the call), and its capture is tried again
        // if it could not start
        if let audio = Self.audioTarget(for: preset, in: content), !stopped, self.preset.source == .teams {
            await followAudio(audio)
        }
        guard let target = try? await Self.resolvedTarget(for: preset, in: content),
              target.shape != shape,
              // Switched to another source or stopped meanwhile
              !stopped, self.preset.source == .teams
        else { return }
        do {
            try await stream.updateContentFilter(target.filter)
            // The preset of now: the microphone may have been switched meanwhile
            if target.size != size { try await stream.updateConfiguration(Self.configuration(for: self.preset, size: target.size)) }
        } catch {
            AppLog.write("can't follow the call window: \(error.localizedDescription)")
            return
        }
        let seen = took(target)
        onWindows?(seen)
    }

    /// A microphone that sends nothing at all is noticed during the call, not after it.
    private func checkMicrophone(after seconds: Double) {
        microphoneCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in
            guard let self, self.microphoneBuffers == 0 else { return }
            self.warn("No audio is coming from the microphone: check which one is chosen in the panel", track: "The microphone")
        }
        microphoneCheck = check
        queue.asyncAfter(deadline: .now() + seconds, execute: check)
    }

    /// Seconds since the start of the recording (of its first piece).
    var elapsed: Double {
        startOffset + CMTimeGetSeconds(CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()), startTime))
    }

    /// Off: from now on mic.m4a gets silence and the live captions stop hearing the recorder; the switch is saved
    /// in muted.jsonl for the transcript. `record` false: a piece still starting after macOS stopped the one before
    /// follows a switch that piece already wrote in muted.jsonl (set before its first sample, on the capture queue).
    func setMicrophone(off: Bool, record: Bool = true) {
        let time = record ? elapsed : 0
        queue.async { [self] in
            microphoneOff = off
            if record { try? MeetingPackage.append(MuteEntry(time: time, off: off), to: package.mutedURL) }
        }
    }

    func mark(note: String? = nil) {
        let time = elapsed
        queue.async { [package] in try? MeetingPackage.append(MarkerEntry(time: time, note: note), to: package.markersURL) }
    }

    /// Closes the capture and its files; a second call does nothing (a piece stopped by macOS is closed before the
    /// next one starts, and again when the recording ends).
    @MainActor func stop() async {
        guard !stopped else { return }
        stopped = true
        await changes.close()
        follower?.cancel()
        sampler?.cancel()
        microphoneCheck?.cancel()
        audioInput?.stop()
        try? await stream?.stopCapture()
        stream = nil
        await stopAudio()
        // Both streams are stopped. Drain queued audio and any slow OCR without
        // blocking the main actor, then take the final snapshots on their own queues.
        await withCheckedContinuation { continuation in
            queue.async { [screenQueue] in
                screenQueue.async { continuation.resume() }
            }
        }
        let writers = queue.sync { [micWriter, callWriter].compactMap { $0 } }
        let stats = screenQueue.sync { frameStats }
        for writer in writers { await writer.finish() }
        await captions.stop()
        AppLog.write("frames received: \(stats.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
        let sizes = [("microphone", micURL), ("call", callURL)].map { name, url in
            let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
            return "\(name) \(bytes.map { String(format: "%.1f MB", Double($0) / 1_000_000) } ?? "missing")"
        }
        AppLog.write("audio tracks\(part > 1 ? " (part \(part))" : ""): \(sizes.joined(separator: ", "))")
    }

    // MARK: - ScreenCaptureKit

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        receive(sampleBuffer, of: type)
    }

    private func receive(_ sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid, CMTimeCompare(sampleBuffer.presentationTimeStamp, startTime) >= 0 else { return }
        switch type {
        case .screen: handleFrame(sampleBuffer)
        case .audio:
            callBuffers.withLock { $0 += 1 }
            append(sampleBuffer, to: &callWriter, url: callURL, channels: 2, track: "The call's audio")
            callCaptioner?.append(sampleBuffer)
            measure(sampleBuffer, microphone: false)
        case .microphone:
            microphoneBuffers += 1
            append(sampleBuffer, to: &micWriter, url: micURL, channels: 1, track: "The microphone", silenced: microphoneOff)
            if !microphoneOff { micCaptioner?.append(sampleBuffer) }
            measure(sampleBuffer, microphone: true)
        @unknown default: break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        // Picture and sound may both be stopped by macOS: the next piece starts once
        guard stopTold.withLock({ told in
            defer { told = true }
            return !told
        }) else { return }
        onStop?(error)
    }

    private func append(
        _ sampleBuffer: CMSampleBuffer, to writer: inout TrackWriter?, url: URL, channels: Int, track: String,
        silenced: Bool = false
    ) {
        if writer == nil {
            guard !lostTracks.contains(track) else { return }
            do {
                writer = try TrackWriter(url: url, channels: channels, start: startTime)
            } catch {
                return warn("\(track) isn't being saved: \(error.localizedDescription)", track: track)
            }
        }
        writer?.silenced = silenced
        writer?.append(sampleBuffer)
        if let failure = writer?.failure { warn("\(track) isn't being saved: \(failure)", track: track) }
    }

    /// Keeps the loudest piece of each track and hands both to the panel every tenth of a second.
    private func measure(_ sampleBuffer: CMSampleBuffer, microphone: Bool) {
        guard let onLevels, let buffer = sampleBuffer.pcmBuffer else { return }
        let level = microphone && microphoneOff ? 0 : buffer.level
        if microphone { levels.microphone = max(levels.microphone, level) } else { levels.call = max(levels.call, level) }
        let now = CMTimeGetSeconds(sampleBuffer.presentationTimeStamp)
        guard now - levels.since >= 0.1 else { return }
        onLevels(levels.microphone, levels.call)
        levels = (0, 0, now)
    }

    private func warn(_ message: String, track: String) {
        guard lostTracks.insert(track).inserted else { return }
        AppLog.write("warning: \(message)")
        onWarning?(message)
    }

    private func handleFrame(_ sampleBuffer: CMSampleBuffer) {
        let selection = screenSelection.withLock { state in
            defer { state.changed = false }
            return state
        }
        if selection.changed {
            lastThumbnail = nil
            speaker = nil
        }
        guard selection.enabled else { return }
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let rawStatus = attachments.first?[.status] as? Int, let status = SCFrameStatus(rawValue: rawStatus)
        else {
            frameStats["without status", default: 0] += 1
            return
        }
        // .blank: nothing of the recorded app on screen (e.g. Teams minimised or on another desktop)
        frameStats[String(describing: status), default: 0] += 1
        guard status == .complete, let pixelBuffer = sampleBuffer.imageBuffer else { return }
        var cgImage: CGImage?
        VTCreateCGImageFromCVPixelBuffer(pixelBuffer, options: nil, imageOut: &cgImage)
        guard let image = cgImage else { return }
        let time = startOffset + CMTimeGetSeconds(CMTimeSubtract(sampleBuffer.presentationTimeStamp, startTime))
        if let onPreview, let small = image.scaled(toWidth: 960) { onPreview(small) }

        autoreleasepool {
            guard let bitmap = RGBAImage(image) else { return }
            // Teams (purple border) and Meet (blue badge) are both looked for, whatever the source: with the whole
            // screen or a browser window the call is somewhere in the picture
            speaker = (speakers.speaker(in: bitmap, image: image), time)
            let thumbnail = bitmap.grayThumbnail()
            if let lastThumbnail, similarity(lastThumbnail, thumbnail) >= 0.95 { return }
            lastThumbnail = thumbnail
            let file = "frames/frame_\(String(format: "%06d", Int(time))).jpg"
            do {
                try writeJPEG(image, to: package.folder.appendingPathComponent(file))
                try MeetingPackage.append(FrameEntry(time: time, file: file), to: package.framesURL)
                frameStats["screenshots saved", default: 0] += 1
            } catch {
                frameStats["screenshots not saved", default: 0] += 1
            }
        }
    }

    /// Every 2 seconds, who the call shows as speaking. Frames arrive only when the screen changes,
    /// so the last reading holds until it is 10 seconds old (e.g. the call window was minimised).
    @MainActor private func startSampler() {
        let timer = DispatchSource.makeTimerSource(queue: screenQueue)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in
            guard let self, self.screenSelection.withLock({ $0.enabled && !$0.changed }) else { return }
            let now = self.elapsed
            let name = self.speaker.flatMap { now - $0.at <= 10 ? $0.name : nil }
            let sample = SpeakingSample(time: now, name: name)
            try? MeetingPackage.append(sample, to: self.package.speakingURL)
            self.onSample?(sample)
            if let name { self.onSpeaker?(name) }
        }
        timer.resume()
        sampler = timer
    }
}

extension CGImage {
    /// A smaller copy, for previews; nil if it cannot be drawn.
    func scaled(toWidth wanted: Int) -> CGImage? {
        guard width > wanted else { return self }
        let height = max(1, self.height * wanted / max(width, 1))
        guard let context = CGContext(
            data: nil, width: wanted, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        context.draw(self, in: CGRect(x: 0, y: 0, width: wanted, height: height))
        return context.makeImage()
    }
}
