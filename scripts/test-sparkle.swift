// Local integration test. Run the production updater without starting capture or loading personal data.
import AppKit

@main @MainActor
final class UpdateHost: NSObject, NSApplicationDelegate {
    private var busy = true
    private lazy var updates = SparkleUpdates { [weak self] in self?.busy ?? true }

    static func main() {
        let app = NSApplication.shared
        let host = UpdateHost()
        app.setActivationPolicy(.accessory)
        app.delegate = host
        withExtendedLifetime(host) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard SparkleUpdates.configured, Bundle.main.bundleIdentifier?.hasPrefix("test.notchscribe.") == true
        else { exit(10) }
        let mode = CommandLine.arguments.last
        if mode == "opt-out" { UserDefaults.standard.set(false, forKey: "automaticUpdateChecks") }
        busy = mode == "busy"
        // Model a user choosing automatic installation. The public default must be off.
        guard !updates.installOnQuit else { exit(12) }
        let notifyOnly = mode == "notify-only"
        if !notifyOnly { updates.installOnQuit = true }
        updates.start()
        if mode == "opt-out" || busy {
            guard updates.automatic == busy else { exit(11) }
            if busy {
                updates.check()
                guard updates.problem != nil else { exit(16) }
            }
            Task {
                try? await Task.sleep(for: .seconds(1))
                NSApp.terminate(nil)
            }
            return
        }
        guard updates.automatic && updates.installOnQuit == !notifyOnly else { exit(13) }
        Task {
            for _ in 0..<450 {
                if notifyOnly, updates.version != nil {
                    guard !updates.installPending else { exit(17) }
                    print("update available")
                    fflush(stdout)
                    NSApp.terminate(nil)
                    return
                }
                if updates.installPending {
                    busy = true
                    guard updates.shouldDelayQuit else { exit(14) }
                    busy = false
                    guard !updates.shouldDelayQuit else { exit(15) }
                    print("ready on quit")
                    fflush(stdout)
                    NSApp.terminate(nil)
                    return
                }
                if let problem = updates.problem {
                    print(problem)
                    exit(20)
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            print("Timed out. Offered version \(updates.version ?? "none")")
            exit(21)
        }
    }
}
