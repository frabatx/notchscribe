import EngineCore

extension SourceOption {
    /// Writes this choice into the preset, so it is offered again next time.
    package func apply(to preset: inout Preset) {
        switch kind {
        case .teams: preset.source = .teams
        case .app(let bundle):
            preset.source = .app
            preset.appBundleID = bundle
        case .window(_, let bundle, let title):
            preset.source = .window
            preset.windowAppBundleID = bundle
            preset.windowTitle = title
        case .display(let id):
            preset.source = .display
            preset.displayID = id
        case .audio: preset.source = .audio
        }
    }

    /// Whether this option is what the preset remembers.
    package func matches(_ preset: Preset, mainDisplay: UInt32) -> Bool {
        switch (kind, preset.source) {
        case (.teams, .teams), (.audio, .audio): return true
        case (.app(let bundle), .app): return bundle == preset.appBundleID
        case (.window(_, let bundle, let title), .window): return bundle == preset.windowAppBundleID && title == preset.windowTitle
        case (.display(let id), .display): return preset.displayID.map { $0 == id } ?? (id == mainDisplay)
        default: return false
        }
    }
}
