import Foundation

/// The apps that make calls, by bundle identifier: the dedicated ones (Teams, Slack, Zoom…) and the browsers, where
/// a call is Meet or another web call.
public enum CallApps {
    private static let dedicated: [(prefix: String, name: String)] = [
        ("com.microsoft.teams", "Teams"), ("com.tinyspeck.slackmacgap", "Slack"), ("us.zoom.xos", "Zoom"),
        ("com.cisco.webex", "Webex"), ("com.webex.", "Webex"), ("com.apple.FaceTime", "FaceTime"),
        ("net.whatsapp.WhatsApp", "WhatsApp"), ("desktop.WhatsApp", "WhatsApp"), ("com.hnc.Discord", "Discord"),
        ("com.skype.skype", "Skype"),
    ]
    private static let browsers: [(prefix: String, name: String)] = [
        ("com.google.Chrome", "Chrome"), ("com.apple.Safari", "Safari"), ("company.thebrowser.Browser", "Arc"),
        ("com.microsoft.edgemac", "Edge"), ("org.mozilla.firefox", "Firefox"), ("com.brave.Browser", "Brave"),
    ]

    /// "Teams", "Slack", "Chrome"…; nil for an app that does not make calls (a dictation, a recorder).
    public static func name(of bundle: String) -> String? {
        (dedicated + browsers).first { bundle.hasPrefix($0.prefix) }?.name
    }

    /// A browser: the microphone there is a web call most of the time, not always.
    public static func isBrowser(_ bundle: String) -> Bool {
        browsers.contains { bundle.hasPrefix($0.prefix) }
    }

    public static func isTeams(_ bundle: String) -> Bool {
        bundle.hasPrefix("com.microsoft.teams")
    }
}

/// When to ask "registro?": once per call, as soon as a call app takes the microphone and nothing is being recorded
/// or closed, whatever the panel shows (a note just saved, a draft to look at). A call already recorded, or
/// answered "no", is not asked again until its app leaves the microphone.
public struct CallOffer: Sendable {
    /// The call apps whose current call was asked about (or recorded)
    private var asked: Set<String> = []

    public init() {}

    /// `apps`: the apps on the microphone now. `canAsk`: nothing is being recorded or closed, no other question
    /// is waiting. `recording`: the calls on now are the one being recorded. Returns the call app to ask about.
    public mutating func update(apps: Set<String>, canAsk: Bool, recording: Bool) -> String? {
        let calls = Set(apps.filter { CallApps.name(of: $0) != nil })
        // An app that left the microphone: its next call is a new one
        asked.formIntersection(calls)
        if recording {
            asked.formUnion(calls)
            return nil
        }
        guard canAsk else { return nil }
        // The dedicated apps first: with Teams and Chrome both on the microphone, the call is the Teams one
        let next = calls.subtracting(asked).sorted { first, second in
            let (a, b) = (CallApps.isBrowser(first), CallApps.isBrowser(second))
            return a == b ? first < second : !a
        }.first
        if let next { asked.insert(next) }
        return next
    }
}
