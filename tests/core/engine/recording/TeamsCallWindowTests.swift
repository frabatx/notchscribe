import EngineCore
import Foundation
import Testing

@Suite struct TeamsCallWindowTests {
    private let account = "Contoso | utente@example.com"

    @Test func titlesSayWhichWindowIsTheCall() {
        #expect(teamsWindowKind("Allineamento NOVA | \(account)") == .call)
        #expect(teamsWindowKind("Meeting in [INT] Condor Prodotto | \(account)") == .call)
        #expect(teamsWindowKind("Lucio Cavallin | \(account)") == .call)
        #expect(teamsWindowKind("Meeting join | Allineamento NOVA | \(account)") == .call)
        #expect(teamsWindowKind("Meeting compact view | Allineamento NOVA | \(account)") == .compactView)
        for other in [
            "Chat | Condor group | \(account)", "Calendar | \(account)", "Activity | ACME - Piattaforma | \(account)",
            "Sharing control bar | \(account)", "Sharing Indicator", "Window", "Teams NRC", "Microsoft Teams", "",
        ] {
            #expect(teamsWindowKind(other) == .other, "\(other)")
        }
        #expect(teamsCallTitle("Meeting compact view | Allineamento NOVA | \(account)") == "Allineamento NOVA | \(account)")
    }

    @Test func theCallIsTheOnlyMeetingWindowOrTheOneWithTheRedButton() {
        let main = TeamsWindow(id: 40, title: "Chat | Condor group | \(account)", onScreen: true)
        let service = TeamsWindow(id: 41, title: "Teams NRC", onScreen: true)
        let call = TeamsWindow(id: 90, title: "Allineamento NOVA | \(account)", onScreen: true)
        #expect(teamsCallWindow([main, service, call])?.window == call)
        // A meeting window left from the call before, and a chat popped out: the red button tells the call apart
        let leftover = TeamsWindow(id: 70, title: "[INT] ACME Stand-up | \(account)", onScreen: true)
        let popOut = TeamsWindow(id: 95, title: "Piero Galassi Righi | \(account)", onScreen: true)
        let windows = [main, leftover, call, popOut]
        #expect(teamsCallCandidates(windows) == [leftover, call, popOut])
        let pick = teamsCallWindow(windows, showingLeave: [90])
        #expect(pick?.window == call && pick?.why == "the only one with the red button to leave")
        // The button not seen anywhere: the newest window
        #expect(teamsCallWindow(windows)?.window == popOut)
        #expect(teamsCallWindow(windows, showingLeave: [70, 90])?.window == call)
    }

    @Test func aMinimisedCallGivesItsCompactViewOrStaysEmpty() {
        let main = TeamsWindow(id: 40, title: "Calendar | \(account)", onScreen: true)
        let call = TeamsWindow(id: 90, title: "Allineamento NOVA | \(account)", onScreen: false)
        let compact = TeamsWindow(id: 91, title: "Meeting compact view | Allineamento NOVA | \(account)", onScreen: true)
        #expect(teamsCallWindow([main, call, compact])?.window == compact)
        #expect(teamsCallWindow([main, call])?.window == call)
        // No call at all: nil, and the whole app is recorded as before
        #expect(teamsCallWindow([main, TeamsWindow(id: 41, title: "Window", onScreen: true)]) == nil)
    }

    @Test func theMeetingIsNamedByTheCallWindow() {
        let titles = [
            "Meeting compact view | Allineamento NOVA | \(account)", "Chat | Condor group | \(account)",
            "Sharing control bar | \(account)", "[INT] ACME Stand-up | \(account)",
        ]
        #expect(meetingTitles(fromWindowTitles: titles) == ["Allineamento NOVA", "[INT] ACME Stand-up"])
        var info = MeetingInfo(
            title: "Call Teams", started: Date(), recorder: "Ferruccio Bellanti", source: "teams", preset: "Call Teams",
            headphones: true, obsidianFolder: nil, windowTitles: titles)
        #expect(info.meetingWindowTitles == titles)
        info.callWindow = titles[3]
        #expect(meetingTitles(fromWindowTitles: info.meetingWindowTitles) == ["[INT] ACME Stand-up"])
        info.callWindow = titles[0]
        #expect(fullMeetingTitle("Allineamento NOVA", windowTitles: info.meetingWindowTitles) == "Allineamento NOVA")
    }

    /// A dark Teams toolbar, as `leaveButtonArea` cuts it at 2 pixels per point, with what is drawn on it.
}
