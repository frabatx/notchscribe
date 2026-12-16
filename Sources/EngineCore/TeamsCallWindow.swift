import Foundation

/// Which Teams window is the call. Teams opens many windows: the main one (chat, calendar, activity…), pop-out
/// chats, a meeting window left over from a call already ended, service windows with no picture. Recording all of
/// them puts the chat on top of the call; notchscribe records only the call's window, recognized by its title and,
/// when two titles could be it, by the red button to leave the call.
///
/// The titles, as Teams writes them:
/// - main window: "Chat | Condor group | Contoso | x@example.com", "Calendar | Contoso | x@example.com"
/// - call: "Allineamento | Contoso | x@example.com", "Meeting in Canale | …", a person's name in a one-to-one call
/// - call window minimised: "Meeting compact view | Allineamento | …"; before joining: "Meeting join | Allineamento | …"
/// - service windows: "Window", "Teams NRC", "Sharing Indicator", "Sharing control bar | …"
public enum TeamsWindowKind: Equatable, Sendable {
    case call
    /// The small window Teams shows when the call window is minimised
    case compactView
    case other
}

/// Teams' own views, first in the title of its main window (English and Italian).
let teamsViews: Set<String> = [
    "chat", "calendario", "calendar", "attività", "activity", "teams", "microsoft teams", "teams nrc", "window",
    "copilot", "onedrive", "app", "apps", "chiamate", "calls", "persone", "people", "notifiche", "notifications",
    "community", "riunione", "meet", "impostazioni", "settings", "file", "files", "sharing control bar",
    "sharing indicator",
]

/// What Teams puts before the meeting's name in a call window that is not showing the call itself.
private let callTitlePrefixes = ["meeting compact view | ", "meeting join | "]

/// The call window's title without what Teams puts before the meeting's name: "Meeting compact view | Allineamento
/// | Contoso | x@example.com" is "Allineamento | Contoso | x@example.com".
public func teamsCallTitle(_ title: String) -> String {
    for prefix in callTitlePrefixes where title.lowercased().hasPrefix(prefix) {
        return String(title.dropFirst(prefix.count))
    }
    return title
}

public func teamsWindowKind(_ title: String) -> TeamsWindowKind {
    let compact = title.lowercased().hasPrefix(callTitlePrefixes[0])
    let parts = teamsCallTitle(title).components(separatedBy: " | ")
    guard parts.count >= 2, let first = parts.first?.trimmingCharacters(in: .whitespaces), !first.isEmpty,
          !teamsViews.contains(first.lowercased())
    else { return .other }
    return compact ? .compactView : .call
}

/// A Teams window as ScreenCaptureKit shows it.
public struct TeamsWindow: Equatable, Sendable {
    /// The number macOS gives the window: a bigger one was opened later
    public var id: UInt32
    public var title: String
    /// On the desktop in front, not minimised
    public var onScreen: Bool

    public init(id: UInt32, title: String, onScreen: Bool) {
        self.id = id
        self.title = title
        self.onScreen = onScreen
    }
}

/// The window chosen as the call, and why (for the log).
public struct TeamsCallPick: Equatable, Sendable {
    public var window: TeamsWindow
    public var why: String
}

/// The windows on screen whose title is a call: when they are more than one, the red button tells them apart.
public func teamsCallCandidates(_ windows: [TeamsWindow]) -> [TeamsWindow] {
    windows.filter { $0.onScreen && teamsWindowKind($0.title) == .call }
}

/// The call's window among Teams' windows; nil when none looks like a call (then the whole app is recorded, as
/// before). `showingLeave`: the windows where the red button to leave the call was seen, looked for only when
/// `teamsCallCandidates` gives more than one.
public func teamsCallWindow(_ windows: [TeamsWindow], showingLeave: Set<UInt32> = []) -> TeamsCallPick? {
    let candidates = teamsCallCandidates(windows)
    if candidates.count == 1 { return TeamsCallPick(window: candidates[0], why: "the only meeting window") }
    if candidates.count > 1 {
        let leaving = candidates.filter { showingLeave.contains($0.id) }
        if leaving.count == 1 { return TeamsCallPick(window: leaving[0], why: "the only one with the red button to leave") }
        // A meeting window left from a call already ended is older than the call on now
        let pool = leaving.isEmpty ? candidates : leaving
        return TeamsCallPick(window: pool.max { $0.id < $1.id }!, why: "the newest of \(pool.count) meeting windows")
    }
    let newest = { (kind: TeamsWindowKind, onScreen: Bool) in
        windows.filter { $0.onScreen == onScreen && teamsWindowKind($0.title) == kind }.max { $0.id < $1.id }
    }
    if let compact = newest(.compactView, true) {
        return TeamsCallPick(window: compact, why: "the compact view (the call's window is minimized)")
    }
    // On another desktop or minimised: the picture stays empty, better than the chat in its place
    if let hidden = newest(.call, false) { return TeamsCallPick(window: hidden, why: "the call's window, not on screen right now") }
    return nil
}

/// Whether a picture of `leaveButtonArea` shows the red button to leave the call: Teams paints it red only in the
/// window of a call in progress (about #D46A6E in the dark theme, #C4314B in the light one), about 15×6 points.
/// `scale`: pixels per point of the picture. A red badge on an icon (about 17 square points) is too small to count.
public func showsLeaveButton(_ image: RGBAImage, scale: Double = 2) -> Bool {
    var red = 0
    image.pixels.withUnsafeBufferPointer { p in
        for i in stride(from: 0, to: p.count - 3, by: 4) {
            let (r, g, b) = (Int(p[i]), Int(p[i + 1]), Int(p[i + 2]))
            if r >= 170 && r - max(g, b) >= 70 { red += 1 }
        }
    }
    return Double(red) >= 25 * scale * scale
}
