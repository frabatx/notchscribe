import EngineCore
import Foundation
import Testing

@Suite struct UnknownVoicesTests {
    /// A print near one of three directions: same direction = same person
    private func voice(_ recording: String, _ label: String, person: Int, noise: Float = 0.2, seconds: Double = 60,
                       kind: TrackKind = .call) -> UnknownVoice {
        var vector = [Float](repeating: 0, count: 8)
        vector[person] = 1
        vector[(person + 3) % 8] = noise
        return UnknownVoice(recording: recording, label: label, kind: kind, seconds: seconds, date: "2026-11-02", vector: vector)
    }

    @Test func sameStrangerInSeveralRecordingsIsOneGroup() {
        let groups = groupVoices([
            voice("a", "S2", person: 0, seconds: 120),
            voice("b", "S1", person: 1, seconds: 40),
            voice("b", "S4", person: 0, noise: 0.4, seconds: 30),
            voice("c", "S3", person: 0, noise: 0.1, seconds: 90),
        ])
        #expect(groups.count == 2)
        #expect(groups[0].map(\.key) == ["a|S2", "c|S3", "b|S4"])
        #expect(groups[1].map(\.key) == ["b|S1"])
    }

    @Test func microphoneAndCallPrintsStayApart() {
        let groups = groupVoices([voice("a", "S2", person: 0), voice("a", "M2", person: 0, kind: .microphone)])
        #expect(groups.count == 2)
    }

    @Test func storeReplacesARecordingAndForgetsNamedAndIgnored() throws {
        var store = UnknownVoices()
        store.replace(recording: "a", with: [voice("a", "S1", person: 0), voice("a", "S2", person: 1)])
        store.replace(recording: "b", with: [voice("b", "S1", person: 2)])
        store.replace(recording: "a", with: [voice("a", "S3", person: 0)])
        #expect(store.voices.map(\.key).sorted() == ["a|S3", "b|S1"])
        store.ignore(["b|S1"])
        #expect(store.proposable.map(\.key) == ["a|S3"])
        // Ignored: the print is deleted, only the key stays
        #expect(store.voices.map(\.key) == ["a|S3"])
        store.remove(["a|S3"])
        #expect(store.voices.isEmpty)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voci-sconosciute-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try store.save(to: url)
        #expect(UnknownVoices.load(from: url).ignored == ["b|S1"])
        #expect(UnknownVoices.load(from: url).voices.isEmpty)
    }

    @Test func anIgnoredVoiceIsNotKeptAgainNorSeparatedAgain() {
        var store = UnknownVoices()
        store.replace(recording: "a", with: [voice("a", "S1", person: 0), voice("a", "S2", person: 1)])
        store.ignore(["a|S2"])
        // The recording processed again: the ignored voice's print is not kept
        store.replace(recording: "a", with: [voice("a", "S1", person: 0), voice("a", "S2", person: 1)])
        #expect(store.voices.map(\.key) == ["a|S1"])
        // `voices --collect` counts it as dealt with
        #expect(store.labels(of: "a") == ["S1", "S2"])
        #expect(store.labels(of: "b").isEmpty)
    }

    @Test func printsThatCanNeverBeShownAreDeleted() {
        var store = UnknownVoices()
        store.replace(recording: "/rec/a", with: [voice("/rec/a", "S1", person: 0), voice("/rec/a", "S2", person: 1)])
        store.replace(recording: "/rec/gone", with: [voice("/rec/gone", "S1", person: 2)])
        store.ignore(["/rec/gone|S3"])
        let forgotten = store.forgetMissingRecordings { $0 == "/rec/a" }
        #expect(forgotten)
        #expect(store.voices.map(\.key) == ["/rec/a|S1", "/rec/a|S2"])
        // The keys not to propose again stay: a disk not connected now may come back
        #expect(store.ignored == ["/rec/gone|S3"])
        let again = store.forgetMissingRecordings { _ in true }
        #expect(!again)

        // S2 named by hand in the transcript: its print goes; S1 is still "Voice 1"
        let transcript = """
            ## Speaker Mapping

            | Label | Name |
            |---|---|
            | S1 (2.0 min) | Voice 1 |
            | S2 (1.5 min) | Giulia Example |
            """
        let named = store.forgetNamed(in: "/rec/a", transcript: transcript)
        #expect(named)
        #expect(store.voices.map(\.key) == ["/rec/a|S1"])
        // Without a Speaker Mapping nothing can be told
        let unknown = store.forgetNamed(in: "/rec/a", transcript: "# Transcript")
        #expect(!unknown)
        #expect(store.voices.count == 1)
    }

    @Test func printsOfVoicesIgnoredWithVersion10AreDroppedOnRead() throws {
        // Version 1.0 kept the print of an ignored voice beside its key
        let old = UnknownVoices(voices: [voice("a", "S1", person: 0), voice("a", "S2", person: 1)], ignored: ["a|S2"])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voci-sconosciute-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try old.save(to: url)
        let read = UnknownVoices.read(from: url)
        #expect(read.hadIgnoredPrints)
        #expect(read.store.voices.map(\.key) == ["a|S1"])
        #expect(read.store.ignored == ["a|S2"])
        // Still dealt with: not separated again
        #expect(read.store.labels(of: "a") == ["S1", "S2"])
        #expect(UnknownVoices.load(from: url).voices.map(\.key) == ["a|S1"])
        try read.store.save(to: url)
        #expect(!UnknownVoices.read(from: url).hadIgnoredPrints)
        #expect(UnknownVoices.read(from: url).store.voices.map(\.key) == ["a|S1"])
    }

    @Test func aCleanUpFindsKeysAndDoesNotUndoAnIgnoreMadeMeanwhile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voci-sconosciute-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try UnknownVoices(voices: [voice("/rec/a", "S1", person: 0), voice("/rec/gone", "S1", person: 1),
                                   voice("/rec/b", "S2", person: 2)]).save(to: url)
        // The clean-up reads its copy: /rec/gone is gone, S2 of /rec/b was named by hand
        let copy = UnknownVoices.load(from: url)
        let transcript = """
            ## Speaker Mapping

            | Label | Name |
            |---|---|
            | S2 (1.5 min) | Giulia Example |
            """
        let gone = copy.printsToForget(exists: { $0 != "/rec/gone" }) { $0 == "/rec/b" ? transcript : nil }
        #expect(gone == ["/rec/gone|S1", "/rec/b|S2"])
        #expect(copy.voices.count == 3)
        // Meanwhile the user ignores /rec/a S1: read, changed, saved
        var meanwhile = UnknownVoices.load(from: url)
        meanwhile.ignore(["/rec/a|S1"])
        try meanwhile.save(to: url)
        // The clean-up's keys go from the store as it is now: the ignore stays
        var fresh = UnknownVoices.load(from: url)
        fresh.remove(gone)
        try fresh.save(to: url)
        let after = UnknownVoices.load(from: url)
        #expect(after.voices.isEmpty)
        #expect(after.ignored == ["/rec/a|S1"])
    }

    @Test func newDiarizationMatchesTheOldLabelsByTime() {
        let old = [SpeakerTurn(speaker: "S1", start: 0, end: 10), SpeakerTurn(speaker: "S2", start: 10, end: 30),
                   SpeakerTurn(speaker: "S1", start: 30, end: 40)]
        let new = [SpeakerTurn(speaker: "A", start: 0, end: 9), SpeakerTurn(speaker: "B", start: 9, end: 31),
                   SpeakerTurn(speaker: "A", start: 31, end: 40), SpeakerTurn(speaker: "C", start: 15, end: 16)]
        // C overlaps only S2, which B already has
        #expect(matchVoices(new, to: old) == ["A": "S1", "B": "S2"])
    }
}
