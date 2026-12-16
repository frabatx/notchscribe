import EngineCore
import Testing

@Suite struct CallOfferTests {
    let teams = "com.microsoft.teams2.modulehost"
    let slack = "com.tinyspeck.slackmacgap"
    let chrome = "com.google.Chrome"

    @Test func callAppsByName() {
        #expect(CallApps.name(of: teams) == "Teams")
        #expect(CallApps.name(of: slack) == "Slack")
        #expect(CallApps.name(of: "com.google.Chrome.helper") == "Chrome")
        #expect(CallApps.name(of: "com.apple.VoiceMemos") == nil)
        #expect(CallApps.isBrowser(chrome) && !CallApps.isBrowser(teams))
    }

    @Test func askedOncePerCall() {
        var offer = CallOffer()
        #expect(offer.update(apps: [], canAsk: true, recording: false) == nil)
        #expect(offer.update(apps: [teams], canAsk: true, recording: false) == teams)
        // Answered (or not): the same call is not asked again
        #expect(offer.update(apps: [teams], canAsk: true, recording: false) == nil)
        // The call ends, the next one is asked again
        #expect(offer.update(apps: [], canAsk: true, recording: false) == nil)
        #expect(offer.update(apps: [teams], canAsk: true, recording: false) == teams)
    }

    @Test func aCallStartedWhileBusyIsAskedWhenTheAppIsFree() {
        var offer = CallOffer()
        // The previous recording is closing: not now…
        #expect(offer.update(apps: [teams], canAsk: false, recording: false) == nil)
        // …but as soon as it can, if the call is still on
        #expect(offer.update(apps: [teams], canAsk: true, recording: false) == teams)
    }

    @Test func theCallBeingRecordedIsNotAskedAgainAfterTheStop() {
        var offer = CallOffer()
        #expect(offer.update(apps: [teams], canAsk: false, recording: true) == nil)
        // Recording stopped by hand, call still on: no question
        #expect(offer.update(apps: [teams], canAsk: true, recording: false) == nil)
        // A new call in another app, started meanwhile: asked
        #expect(offer.update(apps: [teams, slack], canAsk: true, recording: false) == slack)
    }

    @Test func otherAppsAndBrowsers() {
        var offer = CallOffer()
        #expect(offer.update(apps: ["com.apple.VoiceMemos"], canAsk: true, recording: false) == nil)
        #expect(offer.update(apps: [chrome, slack], canAsk: true, recording: false) == slack)
        #expect(offer.update(apps: [chrome, slack], canAsk: true, recording: false) == chrome)
    }
}
