import EngineCore
import Foundation
import Testing

@Suite struct LiveCallTests {
    /// A recording in progress, started at `started`: captions, two screenshots, a moment, the user's points.
    private func makeRecording(in root: URL, started: Date) throws -> MeetingPackage {
        let folder = root.appendingPathComponent("Movies/2026-11-16 11-00-00")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("frames"), withIntermediateDirectories: true)
        let package = MeetingPackage(folder: folder)
        try package.writeInfo(MeetingInfo(
            title: "Call Teams", started: started, recorder: "Ferruccio Bellanti", source: "teams", preset: "Call Teams",
            headphones: true, obsidianFolder: nil, windowTitles: ["[INT] ACME | Allineamento | Contoso | x@example.com"], voiceLibrary: false))
        for line in [
            CaptionLine(time: 30, speaker: "Call", text: "Partiamo dal piano della settimana"),
            CaptionLine(time: 95, speaker: "Tu", text: "La prima parte è pronta"),
            CaptionLine(time: 400, speaker: "Call", text: "Serve rivedere la qualità dei risultati"),
            CaptionLine(time: 610, speaker: "Tu", text: "Ci aggiorniamo venerdì sul piano"),
        ] { try MeetingPackage.append(line, to: package.captionsURL) }
        for (time, file) in [(0.1, "frames/frame_000000.jpg"), (300.2, "frames/frame_000300.jpg")] {
            try Data(file.utf8).write(to: folder.appendingPathComponent(file))
            try MeetingPackage.append(FrameEntry(time: time, file: file), to: package.framesURL)
        }
        try MeetingPackage.append(MarkerEntry(time: 400, note: "qualità"), to: package.markersURL)
        // The screen marks Piero while he opens the call, nobody at 06:40, Lucio a few seconds ago
        for (time, name) in [(22.0, "Piero Galassi Righi"), (24, "Piero Galassi Righi"), (26, nil), (398, nil), (694, "Lucio Cavallin"), (696, "Lucio Cavallin")] as [(Double, String?)] {
            try MeetingPackage.append(SpeakingSample(time: time, name: name), to: package.speakingURL)
        }
        try "- la data di venerdì\n".write(to: folder.appendingPathComponent("punti.md"), atomically: true, encoding: .utf8)
        return package
    }

    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("livecall-\(UUID())")
    }

    @Test func theCallInProgressIsTheAnnouncedOneWhileItIsWritten() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let started = Date().addingTimeInterval(-700)
        let package = try makeRecording(in: root, started: started)
        let announced = CurrentRecording(folder: package.folder.path, started: started)
        let recordings = root.appendingPathComponent("Movies")
        #expect(LiveCall.current(recordings: recordings, announced: announced)?.inProgress == true)
        // Not written for ten minutes: the app stopped badly, it counts as over
        #expect(LiveCall.current(recordings: recordings, announced: announced, now: Date().addingTimeInterval(600))?.inProgress == false)
        // Nothing announced: the last recording
        let last = LiveCall.current(recordings: recordings, announced: nil)
        #expect(last?.inProgress == false && last?.package.folder.lastPathComponent == "2026-11-16 11-00-00")
        // The announcement survives a round trip
        let file = root.appendingPathComponent("in-corso.json")
        try announced.save(to: file)
        #expect(CurrentRecording.load(from: file)?.folder == announced.folder)
        CurrentRecording.clear(at: file)
        #expect(CurrentRecording.load(from: file) == nil)
    }

    @Test func whatWasSaidSearchAndScreen() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let call = LiveCall(package: try makeRecording(in: root, started: Date()), inProgress: true)
        #expect(call.lines().count == 4 && !call.isTranscribed)
        #expect(call.lines(from: 60, to: 420).map(\.time) == [95, 400])
        // Accents and case do not count; failing the phrase, all its words
        #expect(call.search("PIANO").count == 2)
        #expect(call.search("qualita").first?.map(\.time) == [95, 400, 610])
        #expect(call.search("risultati qualità").count == 1)
        #expect(call.search("budget").isEmpty)
        #expect(call.frame(at: nil)?.time == 300.2)
        #expect(call.frame(at: 120)?.time == 0.1)
        try call.addPoint("chiedere a Piero le metriche")
        #expect(try String(contentsOf: call.package.assistantPointsURL, encoding: .utf8).hasPrefix("- chiedere a Piero le metriche (at "))
        let summary = call.summary(map: nil)
        #expect(summary.contains("Live captions: 4 lines") && summary.contains("06:40 (qualità)")
            && summary.contains("la data di venerdì") && summary.contains("chiedere a Piero"))
    }

    @Test func callLinesTakeTheNameOnScreenAndWhoSpeaksNow() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let started = Date().addingTimeInterval(-700)
        let call = LiveCall(package: try makeRecording(in: root, started: started), inProgress: true)
        #expect(call.lines().map(\.speaker) == ["Piero Galassi Righi", "Tu", "Call", "Tu"])
        let now = call.speakingNow(now: started.addingTimeInterval(700))
        #expect(now.hasPrefix("Lucio Cavallin is speaking now") && now.contains("[10:10] You: Ci aggiorniamo"))
        // Nobody marked for a while: the last one, and when
        #expect(call.speakingNow(now: started.addingTimeInterval(760)).contains("the last one marked is Lucio Cavallin, 64 seconds ago"))
        #expect(LiveCall(package: call.package, inProgress: false).speakingNow().hasPrefix("No call is being recorded"))
    }

    @Test func aCallLineTakesWhoTheScreenMarkedMostButNotTheRecorder() {
        let samples = [
            SpeakingSample(time: 10, name: "Melchior Negri"), SpeakingSample(time: 12, name: "Bellanti Ferruccio"),
            SpeakingSample(time: 14, name: "Bellanti Ferruccio"), SpeakingSample(time: 16, name: "Melchior Negri"),
            SpeakingSample(time: 18, name: nil), SpeakingSample(time: 40, name: "Lucio Cavallin"),
        ]
        #expect(LiveCall.screenName(samples, from: 9, to: 19) == "Bellanti Ferruccio")
        // The call's audio has no voice of the recorder, even when Teams lights their tile (surname first)
        #expect(LiveCall.screenName(samples, from: 9, to: 19, excluding: "Ferruccio Bellanti") == "Melchior Negri")
        #expect(LiveCall.screenName(samples, from: 11, to: 15, excluding: "Ferruccio Bellanti") == nil)
        #expect(LiveCall.screenName(samples, from: 20, to: 30) == nil)
    }

    @Test func afterTheCallTheEngineTranscriptWins() {
        let lines = LiveCall.transcriptLines("""
            # Call

            ## Trascrizione

            **Lucio Cavallin** [00:01 → 00:05]
            : Ciao Ferruccio.

            **Ferruccio Bellanti** [1:02:03 → 1:02:10]
            : Ci sentiamo domani.

            ## Analisi Frame
            """)
        #expect(lines == [
            CaptionLine(time: 1, speaker: "Lucio Cavallin", text: "Ciao Ferruccio."),
            CaptionLine(time: 3723, speaker: "Ferruccio Bellanti", text: "Ci sentiamo domani."),
        ])
        #expect(clock(3723) == "1:02:03" && clock(65) == "01:05")
    }

    @Test func theMcpServerAnswers() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let started = Date().addingTimeInterval(-700)
        let package = try makeRecording(in: root, started: started)
        let server = LiveCallServer(
            recordings: root.appendingPathComponent("Movies"), vault: root, screenJPEG: { try? Data(contentsOf: $0) },
            announced: { CurrentRecording(folder: package.folder.path, started: started) })
        func ask(_ method: String, _ params: [String: Any] = [:]) -> [String: Any] {
            (server.handle(["jsonrpc": "2.0", "id": 7, "method": method, "params": params])?["result"] as? [String: Any]) ?? [:]
        }
        func text(_ result: [String: Any]) -> String {
            ((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
        }
        #expect(ask("initialize", ["protocolVersion": "2025-03-26"])["protocolVersion"] as? String == "2025-03-26")
        #expect(server.handle(["jsonrpc": "2.0", "method": "notifications/initialized"]) == nil)
        #expect((ask("tools/list")["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
            == ["current_call", "who_is_speaking", "transcript", "search", "screen", "add_point"])
        // The last 6 minutes count from now (700 s from the start): from about 340 s
        let recent = text(ask("tools/call", ["name": "transcript", "arguments": ["last_minutes": 6]]))
        #expect(recent.contains("[06:40] Call: Serve rivedere") && recent.contains("[10:10] You:") && !recent.contains("01:35"))
        #expect(text(ask("tools/call", ["name": "search", "arguments": ["text": "prima"]])).contains("[01:35] You: La prima"))
        // The Italian names of the sessions started before still answer
        #expect(text(ask("tools/call", ["name": "trascrizione", "arguments": ["ultimi_minuti": 6]])) == recent)
        #expect(text(ask("tools/call", ["name": "cerca", "arguments": ["testo": "prima"]])).contains("[01:35] You: La prima"))
        let screen = ask("tools/call", ["name": "schermo", "arguments": ["minuto": 1]])["content"] as? [[String: Any]]
        #expect(screen?.last?["data"] as? String == Data("frames/frame_000000.jpg".utf8).base64EncodedString())
        #expect(screen?.last?["type"] as? String == "image" && (screen?.first?["text"] as? String)?.contains("00:00") == true)
        #expect(text(ask("tools/call", ["name": "add_point", "arguments": ["text": "rivedere i risultati"]])).contains("Added"))
        #expect(text(ask("tools/call", ["name": "aggiungi_punto", "arguments": ["testo": "e le metriche"]])).contains("Added"))
        #expect(server.handle(["jsonrpc": "2.0", "id": 8, "method": "boh"])?["error"] != nil)
    }
}
