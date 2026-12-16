import Foundation

/// Tells when the call being recorded is over, from the apps using the microphone (read every few seconds).
///
/// An app becomes "the call" once it has held the microphone for `secondsToBeACall`, so a quick dictation does
/// not count. The call is over when every call app has left the microphone for `secondsToEnd`: Teams and Meet
/// keep it open while muted, and a short gap (a headset reconnecting) is not an end.
public struct CallEndWatch: Sendable {
    public static let secondsToBeACall = 20.0
    public static let secondsToEnd = 6.0

    /// Bundle identifiers of the apps that are the call
    public private(set) var callApps: Set<String> = []
    private var holdingSince: [String: Date] = [:]
    private var leftAt: Date?

    public init() {}

    /// Takes one reading of the apps using the microphone; true once, when the call has just ended.
    /// After that it waits for a new call.
    public mutating func update(_ apps: Set<String>, at now: Date) -> Bool {
        holdingSince = holdingSince.filter { apps.contains($0.key) }
        for app in apps {
            let since = holdingSince[app] ?? now
            holdingSince[app] = since
            if now.timeIntervalSince(since) >= Self.secondsToBeACall { callApps.insert(app) }
        }
        guard !callApps.isEmpty else { return false }
        guard callApps.isDisjoint(with: apps) else {
            leftAt = nil
            return false
        }
        let left = leftAt ?? now
        leftAt = left
        guard now.timeIntervalSince(left) >= Self.secondsToEnd else { return false }
        callApps = []
        leftAt = nil
        return true
    }
}
