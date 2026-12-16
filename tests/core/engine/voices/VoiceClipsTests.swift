import EngineCore
import Testing

@Suite struct VoiceClipsTests {
    @Test func longestTurnsFirstAndCut() {
        let turns = [
            SpeakerTurn(speaker: "M1", start: 10, end: 13),
            SpeakerTurn(speaker: "S1", start: 13, end: 40),
            SpeakerTurn(speaker: "M1", start: 50, end: 75),
            SpeakerTurn(speaker: "M1", start: 80, end: 80.4),
            SpeakerTurn(speaker: "M1", start: 90, end: 95),
        ]
        let clips = voiceClips(turns, label: "M1")
        #expect(clips == [VoiceClip(start: 50, end: 60), VoiceClip(start: 90, end: 95), VoiceClip(start: 10, end: 13)])
        #expect(voiceClips(turns, label: "M1", limit: 1).count == 1)
    }

    @Test func onlyShortTurnsStillGiveSomething() {
        let turns = [SpeakerTurn(speaker: "S2", start: 4, end: 4.5), SpeakerTurn(speaker: "S2", start: 9, end: 9.8)]
        #expect(voiceClips(turns, label: "S2") == [VoiceClip(start: 9, end: 9.8), VoiceClip(start: 4, end: 4.5)])
        #expect(voiceClips(turns, label: "M9").isEmpty)
    }
}

@Suite struct VoiceClipOrderTests {
    @Test func cyclesAcrossVoicesAndKeepsGroupsIndependent() {
        var order = VoiceClipOrder()
        let a = VoiceClip(start: 2, end: 4)
        let b = VoiceClip(start: 5, end: 7)
        let c = VoiceClip(start: 8, end: 10)
        let clips = [[a, b], [], [c]]
        #expect(order.next(group: "one", clips: clips)?.clip == a)
        #expect(order.next(group: "two", clips: clips)?.clip == a)
        #expect(order.next(group: "one", clips: clips)?.voice == 2)
        #expect(order.next(group: "one", clips: clips)?.clip == b)
        #expect(order.next(group: "one", clips: clips)?.clip == a)
        #expect(order.next(group: "one", clips: [[]]) == nil)
    }
}
