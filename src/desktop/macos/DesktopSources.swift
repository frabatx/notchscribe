import AppKit
import EngineCore
import EngineMac
import ScreenCaptureKit

/// IDs select live content. The optional key is the only value that can cross a restart.
/// Picker grants and window titles never go to disk.
struct DesktopDevice: Encodable {
    let id: String
    let label: String
    var key: String? = nil
    var needsPicker = false
}

@MainActor
enum DesktopSources {
    static func screens(authorized: Bool) -> [DesktopDevice] {
        NSScreen.screens.enumerated().compactMap { index, screen in
            guard let display = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { return nil }
            let name = index == 0 ? "Main screen" : screen.localizedName
            return DesktopDevice(id: "screen:\(display)",
                label: "\(name) (\(Int(screen.frame.width))×\(Int(screen.frame.height)))", needsPicker: !authorized)
        }
    }

    private static func windowID(_ window: SCWindow) -> String? {
        guard let app = window.owningApplication, !app.bundleIdentifier.isEmpty,
              let launched = NSRunningApplication(processIdentifier: app.processID)?.launchDate else { return nil }
        return "window:\(window.windowID):\(app.processID):\(Int(launched.timeIntervalSince1970)):\(app.bundleIdentifier)"
    }

    static func choices(_ content: SCShareableContent) -> [DesktopDevice] {
        let windows = Dictionary(uniqueKeysWithValues: content.windows.map { ($0.windowID, $0) })
        return SourceCatalog.options(in: content, separateTeams: false).compactMap { option in
            switch option.kind {
            case .app(let bundle) where !bundle.isEmpty:
                return DesktopDevice(id: option.id, label: option.label)
            case .window(let id, _, _):
                guard let window = windows[id], let key = windowID(window) else { return nil }
                return DesktopDevice(id: key, label: option.label)
            default: return nil
            }
        }
    }

    static func grant(_ filter: SCContentFilter, style: SCShareableContentStyle, token: Int32) -> DesktopDevice {
        let id = "grant:\(token)"
        switch style {
        case .application:
            let app = filter.includedApplications.first
            let key = app.flatMap { $0.bundleIdentifier.isEmpty ? nil : "app:" + $0.bundleIdentifier }
            return DesktopDevice(id: id + ":app", label: app.map { "App: " + $0.applicationName } ?? "Shared app",
                                 key: key ?? "app:")
        case .window:
            let window = filter.includedWindows.first
            let name = window?.owningApplication?.applicationName
            return DesktopDevice(id: id, label: name.map { $0 + " window" } ?? "Shared window",
                                 key: window.flatMap(windowID) ?? "window:")
        case .display:
            let screen = filter.includedDisplays.first.map { "screen:\($0.displayID)" }
            let label = screens(authorized: true).first { $0.id == screen }?.label
            return DesktopDevice(id: id, label: label ?? "Shared screen", key: screen ?? "screen:unknown")
        default:
            return DesktopDevice(id: id, label: "Shared source", key: "unknown")
        }
    }

    static func filter(_ id: String) async throws -> SCContentFilter {
        guard CGPreflightScreenCaptureAccess() else { throw Preview.SelectionError.unavailable }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        if id.hasPrefix("app:") {
            let bundle = String(id.dropFirst(4))
            guard !bundle.isEmpty, bundle != Bundle.main.bundleIdentifier else { throw Preview.SelectionError.unavailable }
            return try MacCapture.applicationFilter(bundle: bundle, in: content)
        }
        if id.hasPrefix("window:"),
           let window = content.windows.first(where: { windowID($0) == id }),
           window.owningApplication?.processID != ProcessInfo.processInfo.processIdentifier {
            return SCContentFilter(desktopIndependentWindow: window)
        }
        let displayID = id == "audio" ? "screen:\(CGMainDisplayID())" : id
        guard let display = content.displays.first(where: { "screen:\($0.displayID)" == displayID })
        else { throw Preview.SelectionError.unavailable }
        let app = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        return SCContentFilter(display: display, excludingApplications: app, exceptingWindows: [])
    }
}
