/// Something the user can choose to record, as listed in the panel.
package struct SourceOption: Identifiable, Hashable, Sendable {
    package enum Kind: Hashable, Sendable {
        case teams
        case app(bundleID: String)
        case window(id: UInt32, bundleID: String, title: String)
        case display(id: UInt32)
        case audio
    }

    package let kind: Kind
    package let label: String

    package init(kind: Kind, label: String) {
        self.kind = kind
        self.label = label
    }

    package var id: String {
        switch kind {
        case .teams: return "teams"
        case .app(let bundle): return "app:\(bundle)"
        case .window(let id, _, _): return "window:\(id)"
        case .display(let id): return "display:\(id)"
        case .audio: return "audio"
        }
    }
}

package struct Microphone: Identifiable, Hashable {
    package let id: String
    package let name: String

    package init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

package protocol MicrophoneTest: AnyObject {
    var onLevel: ((Float) -> Void)? { get set }
    func start()
    func stop()
}

/// Reading available devices is separate from starting a recording.
@MainActor
package protocol CaptureDevices {
    var mainDisplay: UInt32 { get }
    func sources() async -> [SourceOption]
    func microphones() -> [Microphone]
    func microphoneID(_ chosen: String?) -> String?
    func name(of microphoneID: String?) -> String?
    func testMicrophone(_ id: String?) -> (any MicrophoneTest)?
    func observeMicrophones(_ changed: @escaping @MainActor () -> Void) -> AnyObject
    func appsUsingMicrophone() -> Set<String>
    func callWindowTitles() -> [String]
}
