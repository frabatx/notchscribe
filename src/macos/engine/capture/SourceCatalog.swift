import AppKit
import EngineCore
import ScreenCaptureKit

/// Lists what is on screen now: Teams, the apps with visible windows, their windows, the screens.
package enum SourceCatalog {
    static func load() async -> [SourceOption] {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else {
            return [SourceOption(kind: .teams, label: "Teams"), SourceOption(kind: .display(id: CGMainDisplayID()), label: "Main screen"),
                    SourceOption(kind: .audio, label: "Audio only")]
        }
        return options(in: content)
    }

    package static func options(in content: SCShareableContent, separateTeams: Bool = true) -> [SourceOption] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        // Real windows only: no menu bar items, panels or tiny helper windows
        let windows = content.windows.filter { window in
            guard let app = window.owningApplication, app.processID != ownPID, window.windowLayer == 0,
                  window.frame.width >= 300, window.frame.height >= 200 else { return false }
            return !(window.title ?? "").isEmpty
        }

        var options: [SourceOption] = []
        // Also with no window on screen: open in the background, Teams still has the call's audio
        if separateTeams, NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier.map(CallApps.isTeams) == true }) {
            options.append(SourceOption(kind: .teams, label: "Teams: call windows and audio"))
        }
        var seenApps = Set<String>()
        for window in windows {
            guard let app = window.owningApplication, !separateTeams || !CallApps.isTeams(app.bundleIdentifier),
                  seenApps.insert(app.bundleIdentifier).inserted else { continue }
            options.append(SourceOption(kind: .app(bundleID: app.bundleIdentifier), label: "App: \(app.applicationName)"))
        }
        options.sort { $0.kind == .teams || ($1.kind != .teams && $0.label < $1.label) }
        for window in windows {
            guard let app = window.owningApplication, let title = window.title else { continue }
            let short = title.count > 40 ? String(title.prefix(40)) + "…" : title
            options.append(SourceOption(
                kind: .window(id: window.windowID, bundleID: app.bundleIdentifier, title: title),
                label: "Window: \(app.applicationName) — \(short)"))
        }
        for (index, display) in content.displays.enumerated() {
            let name = display.displayID == CGMainDisplayID() ? "Main screen" : "Screen \(index + 1)"
            options.append(SourceOption(
                kind: .display(id: display.displayID), label: "\(name) (\(display.width)×\(display.height))"))
        }
        options.append(SourceOption(kind: .audio, label: "Audio only, no screen"))
        return options
    }
}
