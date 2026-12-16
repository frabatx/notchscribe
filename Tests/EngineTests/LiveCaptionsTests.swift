import EngineCore
import Testing

@Suite struct LiveCaptionsTests {
    @Test func speakersHaveIndependentPendingLines() throws {
        var captions = LiveCaptions()
        captions.receive("A", from: "Call", isFinal: false, at: 1, recorder: "Demo")
        let first = try #require(captions.lines.first)
        captions.receive("B", from: "Tu", isFinal: false, at: 2, recorder: "Demo")
        captions.receive("A!", from: "Call", isFinal: true, at: 3, recorder: "Demo")
        captions.receive("C", from: "Call", isFinal: false, at: 5, recorder: "Demo")
        #expect(captions.lines.map(\.text) == ["A!", "B", "C"])
        #expect(captions.lines[0].id == first.id)
        #expect(captions.lines[0].start == 0)
        #expect(captions.lines[2].start == 3)
        #expect(captions.lines[1].shownAs == "You")
    }

    @Test func screenSamplesOnlyNameAnOpenRemoteLine() {
        var captions = LiveCaptions()
        captions.receive("A", from: "Call", isFinal: false, at: 2, recorder: "Demo")
        captions.receive("B", from: "Tu", isFinal: false, at: 2, recorder: "Demo")
        captions.observe(SpeakingSample(time: 2, name: "Demo"), recorder: "Demo")
        #expect(captions.lines[0].name == nil)
        captions.observe(SpeakingSample(time: 3, name: "Example"), recorder: "Demo")
        captions.receive("A!", from: "Call", isFinal: true, at: 4, recorder: "Demo")
        for t in 5...8 {
            captions.observe(SpeakingSample(time: Double(t), name: "Other"), recorder: "Demo")
        }
        #expect(captions.lines.map(\.shownAs) == ["Example", "You"])
    }

    @Test func keepsOnlyTheLastEightLines() {
        var captions = LiveCaptions()
        for i in 1...12 {
            captions.receive(String(i), from: "Call", isFinal: true, at: Double(i), recorder: "Demo")
        }
        #expect(captions.lines.map(\.text) == (5...12).map(String.init))
    }
}
