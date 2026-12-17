import Combine
import Foundation
import Sparkle

/// The signed channel owns its own scheduler. Never attach it to a locally signed source build.
@MainActor
final class SparkleUpdates: NSObject, ObservableObject, SPUUpdaterDelegate, @MainActor SPUStandardUserDriverDelegate {
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
    private var updater: SPUUpdater { controller.updater }
    private let isBusy: () -> Bool
    private var observations: [NSKeyValueObservation] = []
    private var resume: (() -> Void)?
    @Published private(set) var version: String?
    @Published private(set) var installPending = false
    @Published private(set) var problem: String?
    var needsAttention: Bool { resume != nil }
    var shouldDelayQuit: Bool { installPending && isBusy() }

    static var configured: Bool {
        let bundle = Bundle.main
        return bundle.object(forInfoDictionaryKey: "NotchscribeSourceBuild") as? Bool != true
            && bundle.object(forInfoDictionaryKey: "SUFeedURL") != nil
    }

    init(isBusy: @escaping () -> Bool) {
        self.isBusy = isBusy
    }

    var automatic: Bool {
        get { updater.automaticallyChecksForUpdates }
        set {
            updater.automaticallyChecksForUpdates = newValue
            // Keep the user's choice if they later switch back to a source build.
            UserDefaults.standard.set(newValue, forKey: "automaticUpdateChecks")
        }
    }

    var installOnQuit: Bool {
        get { updater.automaticallyDownloadsUpdates }
        set { updater.automaticallyDownloadsUpdates = newValue }
    }

    func start() {
        problem = nil
        let preferences = UserDefaults.standard
        if preferences.object(forKey: "SUEnableAutomaticChecks") == nil,
           let previous = preferences.object(forKey: "automaticUpdateChecks") as? Bool {
            updater.automaticallyChecksForUpdates = previous
        }
        observations = [\SPUUpdater.automaticallyChecksForUpdates, \SPUUpdater.automaticallyDownloadsUpdates].map { key in
            updater.observe(key) { [weak self] _, _ in
                Task { @MainActor in self?.objectWillChange.send() }
            }
        }
        updater.userAgentString = "notchscribe-update-checker"
        do {
            try updater.start()
            if automatic { updater.checkForUpdatesInBackground() }
        } catch {
            problem = "Couldn’t start the updater. Check the release on GitHub."
        }
    }

    private static let busyMessage = "Finish calls, let processing complete and review drafts before updating."

    func check() {
        guard !isBusy() else { problem = Self.busyMessage; return }
        problem = nil
        if let resume {
            self.resume = nil
            resume()
        } else if updater.canCheckForUpdates {
            updater.checkForUpdates()
        }
    }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        if isBusy() { throw NSError(domain: "notchscribe.updates", code: 1,
                                    userInfo: [NSLocalizedDescriptionKey: Self.busyMessage]) }
    }

    // Sparkle owns installation on normal quit. Don't force a relaunch for a background update.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock: @escaping () -> Void) -> Bool {
        installPending = true
        version = item.displayVersionString
        return false
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        installPending = true
        guard isBusy() else { return false }
        resume = installHandler
        version = item.displayVersionString
        problem = Self.busyMessage
        return true
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        installPending = true
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        let failure = error as NSError
        if failure.domain == "notchscribe.updates" { return }
        resume = nil
        installPending = false
        version = nil
        let expected = failure.domain == SUSparkleErrorDomain &&
            [SUError.noUpdateError, .installationCanceledError].contains { Int($0.rawValue) == failure.code }
        problem = expected ? nil : "Couldn’t complete the update (error \(failure.code)). Check again later."
    }

    // A scheduled update waits in the menu bar panel instead of interrupting other apps.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool { false }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        if !handleShowingUpdate { version = update.displayVersionString }
    }

    func standardUserDriverWillFinishUpdateSession() {
        if !installPending { version = nil }
    }
}
