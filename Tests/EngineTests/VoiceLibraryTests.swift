import EngineCore
import Foundation
import Testing

@Suite struct VoiceLibraryTests {
    /// Random prints of 256 numbers are nearly unrelated to each other, as different people's voices are.
    struct Prints {
        var state: UInt64

        mutating func random() -> [Float] {
            (0..<256).map { _ in
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Float(Int64(bitPattern: state >> 11) % 2000) / 1000 - 1
            }
        }

        /// The same voice heard in another recording: `noise` 0.5 gives a similarity of about 0.9
        mutating func near(_ base: [Float], noise: Float = 0.5) -> [Float] {
            let other = unit(random())
            return unit(zip(unit(base), other).map { $0 + noise * $1 })
        }

        func unit(_ v: [Float]) -> [Float] {
            let length = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
            return v.map { $0 / length }
        }
    }

    func library(_ people: [String: [Float]], kind: TrackKind = .call) -> VoiceLibrary {
        var library = VoiceLibrary()
        for (name, print) in people {
            library.learn(name, Voiceprint(vector: print, kind: kind, seconds: 600, date: "2026-10-22", source: "prima"))
        }
        return library
    }

    func screen(_ name: String) -> VoiceName { VoiceName(name: name, basis: .teamsBorder, votes: 30, observed: 40) }

    @Test func knownVoiceIsNamedAndStrangerIsNot() {
        var prints = Prints(state: 1)
        let lucio = prints.random()
        let known = library(["Lucio Cavallin": lucio, "Marco Rossi": prints.random()])
        let result = recognizeVoices(
            names: [:], prints: ["S1": prints.near(lucio), "S2": prints.random()], seconds: ["S1": 300, "S2": 300],
            kind: .call, library: known)
        #expect(result.names["S1"]?.name == "Lucio Cavallin")
        #expect(result.names["S1"]?.basis == .voiceprint)
        #expect((result.names["S1"]?.similarity ?? 0) >= VoiceLibrary.minimumSimilarity)
        #expect(result.names["S2"] == nil)
    }

    @Test func voiceBetweenTwoPeopleStaysAnonymous() {
        var prints = Prints(state: 2)
        let (lucio, marco) = (prints.random(), prints.random())
        let known = library(["Lucio Cavallin": lucio, "Marco Rossi": marco])
        // Sounds about 0.7 like both: above the threshold, but without a clear lead
        let result = recognizeVoices(
            names: [:], prints: ["S1": prints.unit(zip(prints.unit(lucio), prints.unit(marco)).map(+))],
            seconds: ["S1": 300], kind: .call, library: known)
        #expect(result.names["S1"] == nil)
    }

    @Test func aNameGoesToOneVoiceOnly() {
        var prints = Prints(state: 3)
        let lucio = prints.random()
        let known = library(["Lucio Cavallin": lucio])
        let voices = ["S1": prints.near(lucio, noise: 0.6), "S2": prints.near(lucio, noise: 0.3)]
        let result = recognizeVoices(names: [:], prints: voices, seconds: ["S1": 300, "S2": 300], kind: .call, library: known)
        #expect(result.names["S2"]?.name == "Lucio Cavallin")  // the more similar one
        #expect(result.names["S1"] == nil)
        // Already given by the screen: the library does not give it again
        let named = recognizeVoices(
            names: ["S3": screen("Lucio Cavallin")], prints: voices, seconds: ["S1": 300, "S2": 300], kind: .call,
            library: known)
        #expect(named.names["S1"] == nil && named.names["S2"] == nil)
    }

    @Test func shortTalksAreNotMatched() {
        var prints = Prints(state: 4)
        let lucio = prints.random()
        let result = recognizeVoices(
            names: [:], prints: ["S1": prints.near(lucio)], seconds: ["S1": 8], kind: .call,
            library: library(["Lucio Cavallin": lucio]))
        #expect(result.names["S1"] == nil)
    }

    @Test func screenWinsButASwapIsFlagged() {
        // The 27/10 case: the screen (or a hand correction) says Melchior, the voice is Ferruccio's
        var prints = Prints(state: 5)
        let (ferruccio, melchior) = (prints.random(), prints.random())
        let known = library(["Ferruccio Bellanti": ferruccio, "Melchior Negri": melchior])
        let voice = prints.near(ferruccio)
        let result = recognizeVoices(
            names: ["S1": screen("Melchior Negri")], prints: ["S1": voice], seconds: ["S1": 600], kind: .mixed,
            library: known)
        #expect(result.names["S1"]?.name == "Melchior Negri")
        #expect(result.doubtful == ["S1"])
        #expect(result.warnings.first?.contains("maybe a mix-up") == true)
        // ...and a doubted voice is not learned
        var library = known
        let learned = library.learn(
            from: result, prints: ["S1": voice], seconds: ["S1": 600], kind: .mixed, source: "27ott", date: "2026-10-27")
        #expect(learned.isEmpty)
    }

    @Test func cleanMicrophoneIsComparedOnlyWithMicrophones() {
        var prints = Prints(state: 6)
        let ferruccio = prints.random()
        let microphoneOnly = library(["Ferruccio Bellanti": ferruccio], kind: .microphone)
        let fromCall = recognizeVoices(
            names: [:], prints: ["S1": prints.near(ferruccio)], seconds: ["S1": 300], kind: .call, library: microphoneOnly)
        #expect(fromCall.names["S1"] == nil)
        #expect(TrackKind.call.matches(.mixed) && !TrackKind.microphone.matches(.call))
    }

    @Test func onlyCertainNamesAreLearned() {
        var prints = Prints(state: 7)
        let recognition = VoiceRecognition(
            names: [
                "S1": screen("Lucio Cavallin"),
                "S2": VoiceName(name: "Marco Rossi", basis: .voiceprint, votes: 0, observed: 0, similarity: 0.8),
                "S3": VoiceName(name: "Gaetana Faretti", basis: .onlyParticipant, votes: 0, observed: 0),
                "S4": screen("Emiliano Fanti"),
            ],
            warnings: [], doubtful: [])
        var library = VoiceLibrary()
        let learned = library.learn(
            from: recognition, prints: ["S1": prints.random(), "S2": prints.random(), "S3": prints.random(), "S4": prints.random()],
            seconds: ["S1": 300, "S2": 300, "S3": 300, "S4": 30], kind: .call, source: "22ott", date: "2026-10-22")
        // S2 came from the library itself, S3 from a guess, S4 talked too little
        #expect(learned == ["Lucio Cavallin"])
    }

    @Test func printsAreReplacedCappedForgottenAndSaved() throws {
        var prints = Prints(state: 8)
        var library = VoiceLibrary()
        for index in 0..<25 {
            library.learn("Lucio Cavallin", Voiceprint(
                vector: prints.random(), kind: .call, seconds: Double(100 + index), date: "2026-10-\(10 + index % 20)",
                source: "rec\(index)"))
        }
        library.learn("Lucio Cavallin", Voiceprint(vector: prints.random(), kind: .call, seconds: 5, date: "2026-10-30", source: "rec24"))
        let lucio = try #require(library.voices.first)
        #expect(lucio.prints.count == VoiceLibrary.maxPrints)
        #expect(lucio.prints.filter { $0.source == "rec24" }.count <= 1)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voci-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try library.save(to: url)
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(permissions == 0o600)
        var loaded = VoiceLibrary.load(from: url)
        #expect(loaded.voices.first?.prints.count == VoiceLibrary.maxPrints)
        let forgotten = loaded.forget("Lucio Cavallin")
        let again = loaded.forget("Lucio Cavallin")
        #expect(forgotten && loaded.voices.isEmpty && !again)
    }

    @Test func checkedTranscriptNamesTheVoices() {
        let markdown = """
            ## Transcript

            **Lucio Cavallin** [00:00 → 01:00]
            : buongiorno

            **Ferruccio Bellanti** [01:00 → 01:40]
            : ciao

            **Voce 3** [01:40 → 02:30]
            : boh

            **Lucio Cavallin** [02:30 → 03:00]
            : allora
            """
        let turns = [
            SpeakerTurn(speaker: "S1", start: 0, end: 58), SpeakerTurn(speaker: "S1", start: 150, end: 180),
            SpeakerTurn(speaker: "S2", start: 61, end: 100), SpeakerTurn(speaker: "S3", start: 101, end: 149),
        ]
        let names = namesFromTranscript(markdown, turns: turns)
        #expect(names["S1"] == VoiceName(name: "Lucio Cavallin", basis: .checkedByHand, votes: 0, observed: 0))
        #expect(names["S2"]?.name == "Ferruccio Bellanti")
        #expect(names["S3"] == nil)  // "Voce 3" is no name

        var prints = Prints(state: 9)
        var library = VoiceLibrary()
        let learned = library.learn(
            from: VoiceRecognition(names: names, warnings: [], doubtful: []),
            prints: ["S1": prints.random(), "S2": prints.random()], seconds: ["S1": 88, "S2": 39], kind: .mixed,
            source: "21ott", date: "2026-10-21")
        #expect(learned == ["Lucio Cavallin"])  // Ferruccio talked under a minute
    }

    @Test func spellingsOfOneNameAreOnePerson() {
        var prints = Prints(state: 10)
        var library = VoiceLibrary()
        library.learn("Dirk VAN...", Voiceprint(vector: prints.random(), kind: .call, seconds: 300, date: "2026-10-21", source: "a"))
        library.learn("Dirk VANDERSTRAET", Voiceprint(vector: prints.random(), kind: .call, seconds: 300, date: "2026-10-23", source: "b"))
        library.learn("Ferruccio Rossi", Voiceprint(vector: prints.random(), kind: .call, seconds: 300, date: "2026-10-23", source: "b"))
        library.learn("Ferruccio Bellanti", Voiceprint(vector: prints.random(), kind: .call, seconds: 300, date: "2026-10-23", source: "b"))
        #expect(library.voices.map(\.name) == ["Dirk VANDERSTRAET", "Ferruccio Bellanti", "Ferruccio Rossi"])
        #expect(library.voices.first?.prints.count == 2)
    }

    @Test func transcriptSaysTheNameCameFromTheVoice() {
        let result = EngineResult(
            title: "Prova", date: nil, duration: 60, offset: 0, words: [],
            turns: [SpeakerTurn(speaker: "S1", start: 0, end: 30)], utterances: [],
            voiceNames: ["S1": VoiceName(name: "Lucio Cavallin", basis: .voiceprint, votes: 0, observed: 0, similarity: 0.88)],
            speaking: [], participants: [], recorder: nil, frames: [], timings: [:])
        #expect(MarkdownWriter.render(result).contains("recognised by voice (similarity 0.88"))
    }

    @Test func correctedNameIsUsedEvenWhenTheScreenShowsTheWrongOne() throws {
        var prints = Prints(state: 11)
        let silvio = prints.random()
        var known = library(["Conti Silvio": silvio])
        let renamed = known.rename("Conti Silvio", to: "Silvio Conti")
        #expect(renamed)
        #expect(known.voices.map(\.name) == ["Silvio Conti"])
        #expect(known.corrected("Conti Silvio") == "Silvio Conti")
        #expect(known.corrected("Conti Silvi") == "Silvio Conti")  // misread by a letter
        #expect(known.corrected("Lucio Cavallin") == "Lucio Cavallin")
        // Teams still shows "Conti Silvio": the transcript and the library say Silvio Conti
        let result = recognizeVoices(
            names: ["S1": screen("Conti Silvio")], prints: ["S1": prints.near(silvio)], seconds: ["S1": 300],
            kind: .call, library: known)
        #expect(result.names["S1"]?.name == "Silvio Conti")
        #expect(result.warnings.isEmpty)
        let learned = known.learn(
            from: result, prints: ["S1": prints.near(silvio)], seconds: ["S1": 300], kind: .call, source: "30ott",
            date: "2026-10-30")
        #expect(learned == ["Silvio Conti"] && known.voices.count == 1)
        #expect(known.corrected(["Conti Silvio", "Silvio Conti", "Lucio Cavallin"]) == ["Silvio Conti", "Lucio Cavallin"])

        // Saved and loaded again; a library saved before corrections existed still loads
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voci-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try known.save(to: url)
        #expect(VoiceLibrary.load(from: url).corrections == ["Conti Silvio": "Silvio Conti"])
        try Data(#"{"voices":[]}"#.utf8).write(to: url)
        #expect(VoiceLibrary.load(from: url).corrections.isEmpty)
    }

    @Test func renamingIntoAKnownPersonMergesTheVoices() {
        var prints = Prints(state: 12)
        var known = VoiceLibrary()
        known.learn("Folloni Cesario", Voiceprint(vector: prints.random(), kind: .call, seconds: 300, date: "2026-10-28", source: "a"))
        known.learn("Cesario Folloni", Voiceprint(vector: prints.random(), kind: .call, seconds: 200, date: "2026-10-29", source: "b"))
        known.learn("Cesario Folloni", Voiceprint(vector: prints.random(), kind: .call, seconds: 100, date: "2026-10-29", source: "a"))
        let merged = known.rename("Folloni Cesario", to: "Cesario Folloni")
        #expect(merged)
        #expect(known.voices.map(\.name) == ["Cesario Folloni"])
        // One print per recording: "a" was already there
        #expect(known.voices.first?.prints.map(\.source).sorted() == ["a", "b"])
        // A later correction moves the earlier ones too
        let renamedAgain = known.rename("Cesario Folloni", to: "Cesario Follonis")
        #expect(renamedAgain)
        #expect(known.corrected("Folloni Cesario") == "Cesario Follonis")
        #expect(known.corrections["Cesario Follonis"] == nil)
        let unknown = known.rename("Nessuno", to: "Qualcuno")
        let empty = known.rename("Cesario Follonis", to: "  ")
        #expect(!unknown && !empty)
    }
}


@Suite struct MicrophoneVoicesTests {
    typealias Prints = VoiceLibraryTests.Prints
    let me = "Ferruccio Bellanti"

    func library(_ people: [(String, [Float], TrackKind)]) -> VoiceLibrary {
        var library = VoiceLibrary()
        for (index, (name, print, kind)) in people.enumerated() {
            library.learn(name, Voiceprint(vector: print, kind: kind, seconds: 600, date: "2026-10-22", source: "r\(index)"))
        }
        return library
    }

    @Test func oneVoiceIsTheRecorderAsBefore() {
        var prints = Prints(state: 20)
        let result = nameMicrophoneVoices(
            prints: ["M1": prints.random()], seconds: ["M1": 600], recorder: me, isCall: false, library: VoiceLibrary())
        #expect(result.names["M1"] == VoiceName(name: me, basis: .ownMicrophone, votes: 0, observed: 0))
        #expect(result.warnings.isEmpty)
    }

    @Test func inACallTheLoudestIsTheRecorderUntilTheLibraryKnowsThem() {
        var prints = Prints(state: 21)
        let result = nameMicrophoneVoices(
            prints: ["M1": prints.random(), "M2": prints.random(), "M3": prints.random()],
            seconds: ["M1": 900, "M2": 40, "M3": 6], recorder: me, isCall: true, library: VoiceLibrary())
        #expect(result.names["M1"]?.basis == .ownMicrophone)
        #expect(result.names["M2"] == nil)
        #expect(result.warnings.count == 1 && result.warnings[0].contains("M2"))
        // Six seconds cannot be compared: in a call they stay the recorder's
        #expect(result.names["M3"]?.name == me)
    }

    @Test func recorderFoundByVoiceEvenWhenSomeoneElseTalksMore() {
        // The 29/10 14:30 case: 1.4 min of broken phrases from nearby, the recorder's own 0.5 min sounds like them
        var prints = Prints(state: 22)
        let ferruccio = prints.random()
        let known = library([(me, ferruccio, .mixed)])
        let voices = ["M1": prints.random(), "M2": prints.near(ferruccio)]
        let seconds = ["M1": 84.0, "M2": 30.0]
        let result = nameMicrophoneVoices(prints: voices, seconds: seconds, recorder: me, isCall: true, library: known)
        #expect(result.names["M2"]?.name == me && result.names["M2"]?.basis == .voiceprint)
        #expect(result.names["M1"] == nil)
        #expect(result.warnings.contains { $0.contains(" voice M1 (") && $0.contains("background noise") })
        // Neither is learned: the recorder was not the loudest, the other is nobody
        var library = known
        #expect(library.learn(from: result, prints: voices, seconds: seconds, kind: .microphone, source: "x", date: "2026-10-29").isEmpty)
    }

    @Test func inPersonEveryVoiceIsTheRecorderSomeoneKnownOrAStranger() {
        var prints = Prints(state: 23)
        let (ferruccio, lucio) = (prints.random(), prints.random())
        let known = library([(me, ferruccio, .microphone), ("Lucio Cavallin", lucio, .microphone)])
        let result = nameMicrophoneVoices(
            prints: ["M1": prints.near(lucio), "M2": prints.near(ferruccio), "M3": prints.random()],
            seconds: ["M1": 1200, "M2": 900, "M3": 300], recorder: me, isCall: false, library: known)
        #expect(result.names["M2"]?.name == me)
        #expect(result.names["M1"]?.name == "Lucio Cavallin" && result.names["M1"]?.basis == .voiceprint)
        #expect(result.names["M3"] == nil)
    }

    @Test func inPersonWithAnUnknownRecorderTheLoudestIsOnlyAGuess() {
        var prints = Prints(state: 24)
        let voices = ["M1": prints.random(), "M2": prints.random()]
        let seconds = ["M1": 900.0, "M2": 600.0]
        let result = nameMicrophoneVoices(prints: voices, seconds: seconds, recorder: me, isCall: false, library: VoiceLibrary())
        #expect(result.names["M1"]?.basis == .mostOnMicrophone)
        #expect(result.warnings.first?.contains("To be checked") == true)
        var library = VoiceLibrary()
        #expect(library.learn(from: result, prints: voices, seconds: seconds, kind: .microphone, source: "x", date: "2026-10-30").isEmpty)
    }

    @Test func aChangeOfMicrophoneKeepsBothVoicesTheRecorders() {
        var prints = Prints(state: 25)
        let ferruccio = prints.random()
        let result = nameMicrophoneVoices(
            prints: ["M1": prints.near(ferruccio), "M2": prints.near(ferruccio)], seconds: ["M1": 1200, "M2": 500],
            recorder: me, isCall: true, library: library([(me, ferruccio, .mixed)]))
        #expect(result.names["M1"]?.basis == .ownMicrophone && result.names["M2"]?.name == me)
        #expect(result.warnings.isEmpty)
    }

    @Test func inPersonSomeoneElseAloneOnTheMicrophoneIsNotTheRecorder() {
        // The 30/10 test: Piero talked, Ferruccio said little and the diarizer heard one voice
        var prints = Prints(state: 27)
        let ferruccio = prints.random()
        let known = library([(me, ferruccio, .mixed)])
        let piero = ["M1": prints.random()]
        #expect(shouldSplitMicrophone(prints: piero, seconds: ["M1": 200], recorder: me, library: known))
        #expect(!shouldSplitMicrophone(prints: ["M1": prints.near(ferruccio)], seconds: ["M1": 200], recorder: me, library: known))
        #expect(!shouldSplitMicrophone(prints: piero, seconds: ["M1": 200], recorder: me, library: VoiceLibrary()))
        let result = nameMicrophoneVoices(prints: piero, seconds: ["M1": 200], recorder: me, isCall: false, library: known)
        #expect(result.names["M1"] == nil)
        #expect(result.warnings.first?.contains("does not sound like theirs") == true)
        // Told there are two voices, the diarizer finds the recorder: the split is kept
        let split = ["M1": prints.random(), "M2": prints.near(ferruccio)]
        #expect(splitFindsRecorder(prints: split, seconds: ["M1": 168, "M2": 36], recorder: me, library: known))
        #expect(!splitFindsRecorder(prints: ["M1": prints.random(), "M2": prints.random()], seconds: ["M1": 168, "M2": 36],
                                    recorder: me, library: known))
        let named = nameMicrophoneVoices(prints: split, seconds: ["M1": 168, "M2": 36], recorder: me, isCall: false, library: known)
        #expect(named.names["M2"]?.name == me && named.names["M1"] == nil)
        #expect(named.warnings.contains { $0.contains("another person in the room") })
    }

    @Test func aKnownRecorderWhoDoesNotSoundLikeThemselvesIsNotLearned() {
        // Background noise alone on the microphone, the recorder silent
        var prints = Prints(state: 26)
        let result = nameMicrophoneVoices(
            prints: ["M1": prints.random()], seconds: ["M1": 300], recorder: me, isCall: true,
            library: library([(me, prints.random(), .mixed)]))
        #expect(result.names["M1"]?.basis == .mostOnMicrophone)
        #expect(isMicrophoneVoice("M12") && !isMicrophoneVoice("MIC") && !isMicrophoneVoice("S1"))
    }
}

@Suite struct NamingVoicesTests {
    let transcript = """
        # Riunione

        **Duration:** 20m 0s  
        **Speakers (2):** Ferruccio Bellanti, Silvio Scarpelli  

        > ⚠️ Nel microfono di Ferruccio Bellanti c'è anche la voce M1 (1,43 min), che non è Ferruccio Bellanti e non è nell'archivio: qualcuno vicino a Ferruccio Bellanti, o rumore di fondo (frasi spezzate). Non attribuire a Ferruccio Bellanti le sue frasi.

        ## Speaker Mapping

        | Voce | Nome | Come |
        |---|---|---|
        | S1 (10.5 min) | Silvio Scarpelli | segnato a schermo come "sta parlando" (Teams o Meet) 298 volte su 308 |
        | M1 (1.4 min) | Voce 1 | nel microfono di chi registra ma non è lui: qualcuno vicino, o rumore di fondo |
        | M2 (0.5 min) | Ferruccio Bellanti | recognised by voice (similarity 0,90 with the library) |
        | S2 (0.1 min) | Voce 2 | non riconosciuta |

        > Unnamed voices: Voce 1, Voce 2. Persone viste a schermo: Ferruccio Bellanti, Silvio Scarpelli. Chi registra (Ferruccio Bellanti) non ha un riquadro con nome: l'abbinamento va dedotto dal contenuto (chi viene chiamato per nome, chi presenta cosa).

        ## Marked moments ⭐

        - **[00:05:00]** **Voce 1**: ci vediamo domani **Voce 10**: no

        ## Transcript

        **Voce 1** [00:00 → 01:00]
        : buongiorno a tutti

        **Silvio Scarpelli** [01:00 → 02:00]
        : ciao

        **Voce 10** [02:00 → 02:30]
        : altro
        """

    @Test func tableSaysWhichVoiceIsWhere() {
        let table = voiceTable(transcript)
        #expect(table == ["S1": "Silvio Scarpelli", "M1": "Voce 1", "M2": "Ferruccio Bellanti", "S2": "Voce 2"])
    }

    @Test func namingAVoiceRewritesEveryPlaceItAppears() {
        let named = namingVoice(transcript, label: "M1", from: "Voce 1", to: "Nerio Rossi")
        #expect(named.contains("**Nerio Rossi** [00:00 → 01:00]"))
        #expect(named.contains("| M1 (1.4 min) | Nerio Rossi | name given by hand |"))
        #expect(named.contains("**Speakers (3):** Ferruccio Bellanti, Nerio Rossi, Silvio Scarpelli  "))
        #expect(named.contains("> Unnamed voices: Voce 2. Persone viste a schermo:"))
        #expect(named.contains("**Nerio Rossi**: ci vediamo domani **Voce 10**: no"))
        #expect(!named.contains("c'è anche la voce M1"))
        // "Voce 10" is another voice
        #expect(named.contains("**Voce 10** [02:00 → 02:30]"))
        #expect(voiceTable(named)["M1"] == "Nerio Rossi")
        // The names checked by hand are now readable for the voice library
        let turns = [SpeakerTurn(speaker: "X", start: 0, end: 60)]
        #expect(namesFromTranscript(named, turns: turns)["X"]?.name == "Nerio Rossi")
        // The last anonymous voice named: the line goes
        let all = namingVoice(named, label: "S2", from: "Voce 2", to: "Lucia Bianchi")
        #expect(!all.contains("Voci senza nome"))
        // The engine's English warning about a voice on the microphone goes too
        let warning = nameMicrophoneVoices(
            prints: [:], seconds: ["M1": 600, "M2": 90], recorder: "Ferruccio Bellanti", isCall: true, library: VoiceLibrary())
            .warnings.first { $0.contains("M2") }
        #expect(warning?.contains(" voice M2 (") == true)
        let english = "> ⚠️ \(warning ?? "")\n\n| M2 (1.5 min) | Voice 1 | not recognised |\n"
        #expect(!namingVoice(english, label: "M2", from: "Voice 1", to: "Nerio Rossi").contains("there is also the voice M2"))
    }
}
