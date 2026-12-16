import EngineCore
import Foundation
import Testing

@Suite struct CallEndTests {
    let teams = "com.microsoft.teams2"
    let start = Date(timeIntervalSince1970: 0)

    /// Feeds one reading every 3 seconds, as the app does; returns the seconds at which the call ended.
    func run(_ watch: inout CallEndWatch, _ readings: [(seconds: Int, apps: Set<String>)]) -> [Int] {
        var ends: [Int] = []
        var clock = 0
        for reading in readings {
            for _ in stride(from: 0, to: reading.seconds, by: 3) {
                if watch.update(reading.apps, at: start.addingTimeInterval(Double(clock))) { ends.append(clock) }
                clock += 3
            }
        }
        return ends
    }

    @Test func callThatEndsStopsOnce() {
        var watch = CallEndWatch()
        let ends = run(&watch, [(60, [teams]), (30, [])])
        // Teams left the microphone at 60 s: the end comes 6 seconds later, once
        #expect(ends == [66])
    }

    @Test func shortGapIsNotTheEnd() {
        var watch = CallEndWatch()
        let ends = run(&watch, [(60, [teams]), (3, []), (60, [teams])])
        #expect(ends.isEmpty)
        #expect(watch.callApps == [teams])
    }

    @Test func quickDictationIsNotACall() {
        var watch = CallEndWatch()
        let ends = run(&watch, [(30, []), (12, ["com.apple.dictation"]), (60, [])])
        #expect(ends.isEmpty)
    }

    @Test func recordingWithoutACallNeverStops() {
        var watch = CallEndWatch()
        #expect(run(&watch, [(300, [])]).isEmpty)
    }

    @Test func callStartedAfterTheRecordingAndAnotherAppMeanwhile() {
        var watch = CallEndWatch()
        let chrome = "com.google.Chrome.helper"
        // Recording starts before the call; a second app holds the microphone for a while during the call
        let ends = run(&watch, [(15, []), (30, [teams]), (30, [teams, chrome]), (30, [teams]), (30, [])])
        #expect(ends == [111])
    }

    @Test func secondCallInTheSameRecordingEndsAgain() {
        var watch = CallEndWatch()
        let ends = run(&watch, [(30, [teams]), (30, []), (30, [teams]), (30, [])])
        #expect(ends == [36, 96])
    }
}
