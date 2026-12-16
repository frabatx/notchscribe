import AppKit
import EngineCore
import EngineMac

@MainActor
final class CallMonitor {
    private var timer: Timer?
    fileprivate var callOffer = CallOffer()
    fileprivate var offeredCall: String?
    fileprivate var offerText: String?
    fileprivate var callAppsOnMicrophone: Set<String> = []
    fileprivate var callEnd = CallEndWatch()
    fileprivate var micApps: Set<String> = []
    fileprivate var autoStop: Task<Void, Never>?

    func beganRecording() {
        callEnd = CallEndWatch()
        micApps = []
    }

    func start(for model: AppModel) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak model] _ in
            Task { @MainActor in model?.checkCall() }
        }
    }

    deinit { timer?.invalidate() }
}

extension AppModel {
    /// "Record" in the question: records the call it is about, with a source that has its audio. A call in
    /// Slack with Teams as the source would be left out: the source becomes that app (and Teams again for a
    /// Teams call).
    func recordOfferedCall() {
        if let app = callMonitor.offeredCall, prompt == callMonitor.offerText {
            let preset = recordingPreset
            let owner = Self.appBundle(of: app)
            let captured: Bool
            switch preset.source {
            case .display, .audio: captured = true
            case .teams: captured = CallApps.isTeams(app)
            case .app: captured = preset.appBundleID.map { app.hasPrefix($0) } ?? false
            case .window: captured = preset.windowAppBundleID.map { app.hasPrefix($0) } ?? false
            }
            if !captured {
                let name = CallApps.name(of: app) ?? owner
                let option = CallApps.isTeams(app) ? SourceOption(kind: .teams, label: "Teams: call windows and audio")
                    : SourceOption(kind: .app(bundleID: owner), label: "App: \(name)")
                select(source: option)
                AppLog.write("call \(name): recording “\(option.label)” instead of “\(preset.source.label)”")
            }
        }
        callMonitor.offeredCall = nil
        toggleRecording()
    }

    /// The app a process belongs to: "com.google.Chrome" for "com.google.Chrome.helper".
    private static func appBundle(of bundle: String) -> String {
        NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
            .filter { bundle == $0 || bundle.hasPrefix($0 + ".") }
            .max { $0.count < $1.count } ?? bundle
    }

    /// Every few seconds: opens the panel when a Teams call starts (offer to record), and stops the recording
    /// when the call being recorded ends, whatever the app and the source (after a countdown the user can stop).
    fileprivate func checkCall() {
        let apps = services.devices.appsUsingMicrophone()
        let teams = apps.contains(where: CallApps.isTeams)
        if teams != teamsCallActive { teamsCallActive = teams }
        let calls = Set(apps.filter { CallApps.name(of: $0) != nil })
        checkRecording(callOn: !calls.isEmpty)
        if calls != callMonitor.callAppsOnMicrophone {
            callMonitor.callAppsOnMicrophone = calls
            AppLog.write("call apps on the microphone: \(calls.isEmpty ? "none" : calls.sorted().joined(separator: ", "))")
        }
        // The call asked about is over without an answer: the question goes
        if let offered = callMonitor.offeredCall, !apps.contains(offered), prompt == callMonitor.offerText {
            prompt = nil
            callMonitor.offeredCall = nil
        }
        // Whatever the panel shows (a note just saved, a draft to look at): only not while recording or closing
        if let app = callMonitor.callOffer.update(apps: apps, canAsk: !isBusy && !capture.starting && prompt == nil, recording: isRecording) {
            let name = CallApps.name(of: app) ?? app
            callMonitor.offeredCall = app
            callMonitor.offerText = CallApps.isBrowser(app) ? "\(name) is using the microphone: record the call?"
                : "A \(name) call started: record it?"
            prompt = callMonitor.offerText
            AppLog.write("offered to record the call: \(name)")
        }
        updateCallCard(teams: teams)
        guard isRecording else { return }
        // Also the Mac's default changing without plugging anything (chosen in Control Center)
        followMicrophone()
        if apps != callMonitor.micApps {
            callMonitor.micApps = apps
            AppLog.write("on the microphone: \(apps.isEmpty ? "no other app" : apps.sorted().joined(separator: ", "))")
        }
        if callMonitor.callEnd.update(apps, at: Date()), settings.stopsWhenCallEnds, callMonitor.autoStop == nil {
            stopSoon()
        }
    }

    private func stopSoon() {
        let seconds = 10
        autoStopAt = Date().addingTimeInterval(Double(seconds))
        prompt = "Call ended: stopping the recording"
        AppLog.write("call ended: stopping the recording in \(seconds) s")
        callMonitor.autoStop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, self.isRecording else { return }
            self.callMonitor.autoStop = nil
            AppLog.write("recording stopped by itself at the end of the call")
            await self.stop()
        }
    }

    /// "Keep recording": the recording goes on, and stops by itself only when a next call ends.
    func keepRecording() {
        prompt = nil
        cancelAutoStop()
    }

    func cancelAutoStop() {
        callMonitor.autoStop?.cancel()
        callMonitor.autoStop = nil
        autoStopAt = nil
    }
}
