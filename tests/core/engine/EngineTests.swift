import EngineCore
import Foundation
import Testing

@Suite struct AlignmentTests {
    @Test func tokensMergeIntoWords() {
        let tokens = [
            TimedToken(token: " Cia", start: 0, end: 0.2), TimedToken(token: "o", start: 0.2, end: 0.3),
            TimedToken(token: " a", start: 0.4, end: 0.5), TimedToken(token: " tutti,", start: 0.6, end: 0.9),
        ]
        let words = mergeTokensIntoWords(tokens)
        #expect(words.map(\.text) == ["Ciao", "a", "tutti,"])
        #expect(words[0].start == 0 && words[0].end == 0.3)
    }

    @Test func wordsGoToTheOverlappingVoice() {
        let words = [Word(text: "uno", start: 0.1, end: 0.4), Word(text: "due", start: 2.1, end: 2.5)]
        let turns = [SpeakerTurn(speaker: "S1", start: 0, end: 1), SpeakerTurn(speaker: "S2", start: 2, end: 3)]
        #expect(assignSpeakers(words: words, turns: turns).map(\.speaker) == ["S1", "S2"])
    }

    @Test func wordsInGapsGoToTheNearestVoice() {
        let words = [Word(text: "ehm", start: 1.6, end: 1.8)]
        let turns = [SpeakerTurn(speaker: "S1", start: 0, end: 1), SpeakerTurn(speaker: "S2", start: 2, end: 3)]
        #expect(assignSpeakers(words: words, turns: turns).map(\.speaker) == ["S2"])
    }

    @Test func sparseTurnsNeedUnambiguousTiming() {
        let turns = [
            SpeakerTurn(speaker: "A", start: 1, end: 2), SpeakerTurn(speaker: "B", start: 2.3, end: 4),
            SpeakerTurn(speaker: "A", start: 3, end: 3.4), SpeakerTurn(speaker: "B", start: 3.6, end: 4.1),
        ]
        let words = [0.0, 0.8, 1.5, 2.1, 2.32, 3.16, 3.7, 4.22, 42].map {
            Word(text: "word", start: $0, end: $0 + 0.08)
        }
        let policy = SpeakerAssignment.supported(maxGap: 0.24, fallback: "call")
        let result = assignSpeakers(words: words, turns: turns.reversed(), policy: policy)
        #expect(result.map(\.speaker) == ["call", "A", "A", "call", "B", "call", "B", "B", "call"])
        #expect(result.map(\.word) == words)
        #expect(assignSpeakers(words: words, turns: [], policy: policy).allSatisfy { $0.speaker == "call" })
    }

    @Test func utterancesSplitOnVoiceChangeAndLongPauses() {
        let labeled: [(word: Word, speaker: String)] = [
            (Word(text: "a", start: 0, end: 0.5), "S1"), (Word(text: "b", start: 0.6, end: 1), "S1"),
            (Word(text: "c", start: 5, end: 5.5), "S1"), (Word(text: "d", start: 5.6, end: 6), "S2"),
        ]
        let utterances = groupUtterances(labeled)
        #expect(utterances.map(\.text) == ["a b", "c", "d"])
        #expect(consolidate(utterances).map(\.text) == ["a b c", "d"])
    }

    @Test func voicesTakeTheMajorityTeamsName() {
        let turns = [SpeakerTurn(speaker: "S1", start: 0, end: 10), SpeakerTurn(speaker: "S2", start: 10, end: 20)]
        let samples = [2.0, 4, 6, 8].map { SpeakingSample(time: $0, name: "Emiliano Fanti") }
            + [12.0, 14].map { SpeakingSample(time: $0, name: "Melchior Negri") }
        let names = nameVoices(turns: turns, samples: samples)
        #expect(names["S1"]?.name == "Emiliano Fanti")
        #expect(names["S2"] == nil)  // only 2 votes: below the minimum, stays anonymous
    }

    @Test func occasionalHighlightsDoNotNameAVoice() {
        // Someone else's tile lit for 4 of 10 looks: not enough to call the voice by that name
        let turns = [SpeakerTurn(speaker: "S2", start: 0, end: 20)]
        let samples = (0..<10).map { SpeakingSample(time: Double($0) * 2, name: $0 < 4 ? "Melchior Negri" : nil) }
        #expect(nameVoices(turns: turns, samples: samples)["S2"] == nil)
    }

    @Test func tileNamesLoseWhatIconsAddToThem() {
        #expect(cleanTileName("Kristoffer ... e") == "Kristoffer ...")
        #expect(cleanTileName("Kristoffer ... «") == "Kristoffer ...")
        #expect(cleanTileName("Donati Maria Serena ie") == "Donati Maria Serena")
        #expect(cleanTileName("-Lucio Cavallin") == "Lucio Cavallin")
        #expect(cleanTileName("Maria de Luca") == "Maria de Luca")
        #expect(cleanTileName("Ferruccio B...") == "Ferruccio B...")
    }

    @Test func readingsOfOneNameCountTogether() {
        // Meet cuts and OCR misreads: still one person, and a long talk with a clear lead gets the name
        let turns = [SpeakerTurn(speaker: "S2", start: 0, end: 200)]
        let readings = Array(repeating: "Ferruccio B...", count: 40) + Array(repeating: "Ferruccio Bellanti", count: 5)
            + Array(repeating: "Lucio Cavallin", count: 15) + Array(repeating: "Lucio Cavall", count: 5)
        let samples = readings.enumerated().map { SpeakingSample(time: Double($0.offset), name: $0.element) }
            + (0..<35).map { SpeakingSample(time: 100 + Double($0), name: nil) }
        let names = nameVoices(turns: turns, samples: samples)
        #expect(names["S2"]?.name == "Ferruccio Bellanti")  // 45 of 100 looks, more than twice Lucio's 20
        let canonical = canonicalNames(readings + ["Lunio Cavallin", "Ferruccio Rossi"])
        #expect(canonical["Lucio Cavall"] == "Lucio Cavallin" && canonical["Lunio Cavallin"] == "Lucio Cavallin")
        #expect(canonical["Ferruccio Rossi"] == "Ferruccio Rossi")
    }

    @Test func voiceWithNoNamedTileLitIsTheRecorder() {
        let turns = [
            SpeakerTurn(speaker: "S1", start: 0, end: 10), SpeakerTurn(speaker: "S2", start: 10, end: 30),
            SpeakerTurn(speaker: "S3", start: 30, end: 40),
        ]
        let samples = [2.0, 4, 6, 8].map { SpeakingSample(time: $0, name: "Emiliano Fanti") }
            + [12.0, 14, 16, 18, 20, 22, 24].map { SpeakingSample(time: $0, name: $0 == 24 ? "Emiliano Fanti" : nil) }
            + [32.0, 34, 36].map { SpeakingSample(time: $0, name: $0 == 36 ? nil : "Melchior Negri") }
        let names = nameVoices(turns: turns, samples: samples, recorder: "Ferruccio Bellanti")
        #expect(names["S1"]?.name == "Emiliano Fanti")
        #expect(names["S2"] == VoiceName(name: "Ferruccio Bellanti", basis: .recorder, votes: 6, observed: 7))
        #expect(names["S3"]?.name == nil)  // 2 votes out of 3: below the minimum of 3
    }

    @Test func twoPersonCallNamesTheOtherVoiceFromTheScreen() {
        // No tile is ever lit: S1 is the recorder, S2 the only other name on screen, S3 a stray fragment
        let turns = [
            SpeakerTurn(speaker: "S1", start: 0, end: 20), SpeakerTurn(speaker: "S2", start: 20, end: 40),
            SpeakerTurn(speaker: "S3", start: 40, end: 41),
        ]
        let samples = stride(from: 1.0, to: 20, by: 2).map { SpeakingSample(time: $0, name: nil) }
        let names = nameVoices(
            turns: turns, samples: samples, recorder: "Ferruccio Bellanti",
            participants: ["Melchior Negri", "Ferruccio Bellanti"])
        #expect(names["S1"]?.basis == .recorder)
        #expect(names["S2"] == VoiceName(name: "Melchior Negri", basis: .onlyParticipant, votes: 0, observed: 0))
        #expect(names["S3"] == nil)
    }

    @Test func chatContactsOutsideTheCallDoNotHideTheRemoteSpeaker() {
        let contact = "Alex Rossi", speaker = "Sam Lee"
        let controls = ["People", "Camera", "Share", "Leave"]
        var screen = ScreenParticipants()
        screen.observe(people: [speaker, contact], lines: ["Chat", "People"])
        screen.observe(people: [speaker, speaker], lines: controls)
        screen.observe(people: [speaker], lines: controls)
        screen.observe(people: [speaker, contact], lines: ["Chat", "People"])
        #expect(screen.namesSeen == [contact, speaker])
        #expect(screen.participants == [speaker])
        let turns = [SpeakerTurn(speaker: "S1", start: 5, end: 100), SpeakerTurn(speaker: "S2", start: 110, end: 120)]
        let names = nameVoices(turns: turns, samples: [], participants: screen.participants, recorderOnOwnTrack: true)
        #expect(names["S1"]?.name == speaker)
        #expect(names["S2"] == nil)
    }

    @Test func autoHiddenControlsAndGroupCallsPreserveAmbiguity() {
        let first = "Alex Rossi", second = "Sam Lee"
        let controls = ["Persone", "Condividi", "Abbandona"]
        var screen = ScreenParticipants()
        screen.observe(people: [first, first], lines: controls)
        #expect(screen.participants.isEmpty)
        screen.observe(people: [first, second], lines: [])
        screen.observe(people: [first, second], lines: [])
        #expect(screen.participants == [first, second])
        screen.observe(people: [first], lines: controls)
        #expect(screen.participants == [first, second])
        let turns = [SpeakerTurn(speaker: "S1", start: 0, end: 10)]
        #expect(nameVoices(turns: turns, samples: [], participants: screen.participants, recorderOnOwnTrack: true).isEmpty)
    }

    @Test func twoPersonCallWithoutAnyClueStaysAnonymous() {
        // Both voices talk with no tile lit: nothing tells them apart, so no name is guessed
        let turns = [SpeakerTurn(speaker: "S1", start: 0, end: 20), SpeakerTurn(speaker: "S2", start: 20, end: 40)]
        let samples = stride(from: 1.0, to: 40, by: 2).map { SpeakingSample(time: $0, name: nil) }
        let names = nameVoices(
            turns: turns, samples: samples, recorder: "Ferruccio Bellanti", participants: ["Melchior Negri"])
        #expect(names.isEmpty)
    }

    @Test func truncatedTeamsNamesAreCompleted() {
        let names = [
            "S1": VoiceName(name: "Dirk VAN...", basis: .teamsBorder, votes: 9, observed: 10),
            "S2": VoiceName(name: "Giordano D…", basis: .teamsBorder, votes: 9, observed: 10),
            "S3": VoiceName(name: "Emiliano Fanti", basis: .teamsBorder, votes: 9, observed: 10),
        ]
        let completed = completeTruncatedNames(names, using: ["Dirk VANDERSTRAET", "Emiliano Fanti"])
        #expect(completed["S1"]?.name == "Dirk VANDERSTRAET")
        #expect(completed["S2"]?.name == "Giordano D…")  // no full name seen: left as is
        #expect(completed["S3"]?.name == "Emiliano Fanti")
    }

    @Test func personNamesAreTellFromInterfaceText() {
        #expect(looksLikePersonName("Melchior Negri"))
        #expect(looksLikePersonName("Kristoffer DANNENBERG"))
        #expect(!looksLikePersonName("Microsoft Teams"))
        #expect(!looksLikePersonName("Change settings"))
        #expect(!looksLikePersonName("Leave"))
        // Chrome menu bar and Slack search bar, read in a Google Meet recording
        #expect(!looksLikePersonName("Bookmarks Profiles"))
        #expect(!looksLikePersonName("Search NOVA"))
        #expect(looksLikePersonName("Lucio Cavallin"))
    }

    @Test func micWordsEchoingTheCallAreDropped() {
        // Without headphones the microphone hears the call: "budget" at 10.2 s is the speakers, not the recorder
        let call = [Word(text: "Il", start: 10, end: 10.1), Word(text: "budget,", start: 10.2, end: 10.6)]
        let mic = [Word(text: "budget", start: 10.4, end: 10.8), Word(text: "Ok", start: 12, end: 12.2)]
        #expect(removeEcho(micWords: mic, callWords: call).map(\.text) == ["Ok"])
    }

    @Test func recorderTurnsComeFromMicWords() {
        let words = [Word(text: "a", start: 0, end: 0.5), Word(text: "b", start: 1, end: 1.5), Word(text: "c", start: 5, end: 5.5)]
        let turns = turnsFromWords(words, speaker: "MIC")
        #expect(turns == [SpeakerTurn(speaker: "MIC", start: 0, end: 1.5), SpeakerTurn(speaker: "MIC", start: 5, end: 5.5)])
    }

    @Test func callTrackWithOneVoiceTakesTheOnlyOtherName() {
        // Recorder on the microphone track: the call holds only the other person of a two-person call
        let turns = [SpeakerTurn(speaker: "S1", start: 0, end: 30)]
        let names = nameVoices(
            turns: turns, samples: [], recorder: "Ferruccio Bellanti",
            participants: ["Ferruccio Bellanti", "Melchior Negri"], recorderOnOwnTrack: true)
        #expect(names["S1"]?.name == "Melchior Negri")
    }

    @Test func packageLinesRoundTrip() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("notchscribe-test-\(UUID()).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        try MeetingPackage.append(SpeakingSample(time: 2, name: "Emiliano Fanti"), to: file)
        try MeetingPackage.append(SpeakingSample(time: 4, name: nil), to: file)
        let read = MeetingPackage.readLines(SpeakingSample.self, from: file)
        #expect(read == [SpeakingSample(time: 2, name: "Emiliano Fanti"), SpeakingSample(time: 4, name: nil)])
    }

    @Test func timesFormatAndParse() {
        #expect(formatTimestamp(75) == "01:15")
        #expect(formatTimestamp(3725) == "1:02:05")
        #expect(parseTime("10:00") == 600)
        #expect(parseTime("1:02:05") == 3725)
        #expect(parseTime("abc") == nil)
    }

    @Test func namesAreFilteredFromOtherText() {
        #expect(looksLikeName("Kristoffer DANNENBERG"))
        #expect(!looksLikeName("01:27:16"))
        #expect(!looksLikeName("mario.rossi@example.org"))
        #expect(!looksLikeName("KD"))
    }
}

@Suite struct VisionTests {
    /// A dark 400×300 frame with an optional purple outline (Teams' "is speaking" colour).
    func frame(outline: PixelRect?, filled: Bool = false) -> RGBAImage {
        let (w, h) = (400, 300)
        var pixels = [UInt8](repeating: 30, count: w * h * 4)
        if let rect = outline {
            for y in Int(rect.minY)..<Int(rect.maxY) {
                for x in Int(rect.minX)..<Int(rect.maxX) {
                    let edge = y < Int(rect.minY) + 3 || y >= Int(rect.maxY) - 3 || x < Int(rect.minX) + 3 || x >= Int(rect.maxX) - 3
                    guard edge || filled else { continue }
                    let i = (y * w + x) * 4
                    (pixels[i], pixels[i + 1], pixels[i + 2]) = (127, 133, 245)
                }
            }
        }
        return RGBAImage(width: w, height: h, pixels: pixels)
    }

    @Test func findsTheOutlinedTile() throws {
        let tile = try #require(ActiveSpeakerDetector.speakerTile(in: frame(outline: PixelRect(x: 50, y: 40, width: 160, height: 90))))
        #expect(abs(tile.minX - 50) <= 2 && abs(tile.minY - 40) <= 2)
        #expect(abs(tile.width - 160) <= 4 && abs(tile.height - 89) <= 4)
    }

    @Test func ignoresFilledPurpleShapes() {
        #expect(ActiveSpeakerDetector.speakerTile(in: frame(outline: PixelRect(x: 50, y: 40, width: 160, height: 90), filled: true)) == nil)
        #expect(ActiveSpeakerDetector.speakerTile(in: frame(outline: nil)) == nil)
    }

    @Test func thumbnailsDetectChanges() {
        let plain = frame(outline: nil).grayThumbnail()
        let outlined = frame(outline: PixelRect(x: 0, y: 0, width: 400, height: 300), filled: true).grayThumbnail()
        #expect(similarity(plain, plain) == 1)
        #expect(similarity(plain, outlined) < 0.95)
    }
}
