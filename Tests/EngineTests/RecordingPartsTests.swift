import EngineCore
import Foundation
import Testing

@Suite struct RecordingPartsTests {
    @Test func resumesUnlessTheUserStoppedItOrItKeepsStopping() {
        var policy = ResumePolicy()
        let now = Date()
        let answers = [
            policy.allows(byUser: true, at: now),
            policy.allows(byUser: false, at: now),
            policy.allows(byUser: false, at: now.addingTimeInterval(30)),
            policy.allows(byUser: false, at: now.addingTimeInterval(60)),
            // A fourth time within two minutes: it gives up
            policy.allows(byUser: false, at: now.addingTimeInterval(90)),
            // Later on, again
            policy.allows(byUser: false, at: now.addingTimeInterval(300)),
        ]
        #expect(answers == [false, true, true, true, false, true])
    }
}
