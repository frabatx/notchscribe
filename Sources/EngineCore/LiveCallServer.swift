import Foundation

/// The MCP server of `notchscribe-engine mcp`: JSON-RPC messages, one per line, on standard input and output (the
/// "stdio" transport: Claude starts the program itself, nothing listens on the network). It gives Claude Code, the
/// Claude app or Codex the call being recorded, or the last one: what has been said, the screen, the moments marked.
public final class LiveCallServer {
    private let recordings: URL
    private let vault: URL
    private let announced: () -> CurrentRecording?
    private let screenJPEG: (URL) -> Data?
    private let now: () -> Date

    public init(
        recordings: URL, vault: URL, screenJPEG: @escaping (URL) -> Data?,
        announced: @escaping () -> CurrentRecording? = { CurrentRecording.load() },
        now: @escaping () -> Date = Date.init
    ) {
        self.recordings = recordings
        self.vault = vault
        self.screenJPEG = screenJPEG
        self.announced = announced
        self.now = now
    }

    static let instructions = """
        notchscribe records the calls of the person using it, on their Mac. These tools read the call being recorded \
        now or, if there is none, the last one recorded. While the call is in progress the words come from the live \
        captions ("You" is the person recording; the others have the name Teams or Meet marked while they spoke, or \
        "Call" if they marked nobody) and may have wrong words: say so when you quote someone. For "who is speaking \
        now" there is who_is_speaking. Once the call is over and transcribed, the full transcript with the names \
        arrives. The screen is saved at every change: with "screen" you see a slide or a diagram shown in the call \
        (for example to redo it in draw.io or in HTML). Past calls are in the notes and their transcripts, in the \
        notes folder (`notchscribe-engine settings` says where it is).
        """

    static let tools: [[String: Any]] = [
        [
            "name": "current_call",
            "description": "The call being recorded now (or the last one): since when, Teams meeting, project, who spoke on screen, how many captions and pictures, marked moments and points for the note. Call this first.",
            "inputSchema": ["type": "object", "properties": [String: Any]()],
        ],
        [
            "name": "who_is_speaking",
            "description": "Who is speaking now in the call (from the Teams or Meet screen, checked every 2 seconds, and from the recorder's microphone), with the phrases of the last 30 seconds. Immediate answer.",
            "inputSchema": ["type": "object", "properties": [String: Any]()],
        ],
        [
            "name": "transcript",
            "description": "What was said in the call, line by line with the time from the start. Without arguments, everything; with last_minutes only the most recent part; or a range with from_minute and to_minute.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "last_minutes": ["type": "number", "description": "Only the last N minutes"],
                    "from_minute": ["type": "number", "description": "From this minute from the start of the call"],
                    "to_minute": ["type": "number", "description": "Up to this minute from the start of the call"],
                ],
            ],
        ],
        [
            "name": "search",
            "description": "Where something was talked about in the call: the lines that contain it (case and accents do not count), each with the line before and the one after.",
            "inputSchema": [
                "type": "object",
                "properties": ["text": ["type": "string", "description": "Word, name or phrase to look for"]],
                "required": ["text"],
            ],
        ],
        [
            "name": "screen",
            "description": "The picture of the recorded screen: the last one (now) or the one at a given minute of the call. To see slides, diagrams, shared documents.",
            "inputSchema": [
                "type": "object",
                "properties": ["minute": ["type": "number", "description": "Minute from the start of the call; without it, the last picture"]],
            ],
        ],
        [
            "name": "add_point",
            "description": "Adds a point the call's note must include (the note is prepared once the call is over). Only with a call being recorded.",
            "inputSchema": [
                "type": "object",
                "properties": ["text": ["type": "string", "description": "The point, in one or two sentences"]],
                "required": ["text"],
            ],
        ],
    ]

    /// The tools' Italian names, as the sessions started before 2026-12 still call them
    static let italianTools = [
        "call_in_corso": "current_call", "chi_sta_parlando": "who_is_speaking", "trascrizione": "transcript",
        "cerca": "search", "schermo": "screen", "aggiungi_punto": "add_point",
    ]
    /// The same for the arguments
    static let italianArguments = [
        "testo": "text", "minuto": "minute", "ultimi_minuti": "last_minutes", "dal_minuto": "from_minute", "al_minuto": "to_minute",
    ]

    /// The answer to one message; nil for a notification (no id).
    public func handle(_ message: [String: Any]) -> [String: Any]? {
        guard let id = message["id"] else { return nil }
        let params = message["params"] as? [String: Any] ?? [:]
        switch message["method"] as? String ?? "" {
        case "initialize":
            let asked = params["protocolVersion"] as? String ?? ""
            let version = ["2025-06-18", "2025-03-26", "2024-11-05"].contains(asked) ? asked : "2025-06-18"
            return reply(id, [
                "protocolVersion": version, "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": "notchscribe", "version": "1.0"], "instructions": Self.instructions,
            ])
        case "ping":
            return reply(id, [String: Any]())
        case "tools/list":
            return reply(id, ["tools": Self.tools])
        case "tools/call":
            return reply(id, call(params["name"] as? String ?? "", params["arguments"] as? [String: Any] ?? [:]))
        case let method:
            return ["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Unknown method: \(method)"]]
        }
    }

    private func reply(_ id: Any, _ result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private func text(_ text: String, error: Bool = false) -> [String: Any] {
        ["content": [["type": "text", "text": text]], "isError": error]
    }

    private func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
    }

    /// One tool, on the call being recorded or the last one. The Italian names of tools and arguments work too.
    func call(_ name: String, _ given: [String: Any]) -> [String: Any] {
        guard let call = LiveCall.current(recordings: recordings, announced: announced(), now: now()) else {
            return text("No notchscribe recordings found in \(recordings.path).", error: true)
        }
        var arguments = given
        for (italian, english) in Self.italianArguments where arguments[english] == nil {
            if let value = given[italian] { arguments[english] = value }
        }
        let which = call.inProgress ? "call in progress" : "last recorded call, not in progress"
        switch Self.italianTools[name] ?? name {
        case "current_call":
            return text(call.summary(map: ProjectMap.load(vault: vault), now: now()))

        case "who_is_speaking":
            return text(call.speakingNow(now: now()))

        case "transcript":
            let all = call.lines()
            guard !all.isEmpty else {
                return text(call.inProgress ? "No lines yet: the captions arrive when a phrase ends (or they are turned off in the panel)."
                    : "This recording has neither captions nor a transcript.")
            }
            // "The last minutes" of a call in progress count from now, not from the last line said
            let started = (try? call.package.readInfo())?.started
            let end = call.inProgress ? started.map { now().timeIntervalSince($0) } ?? all.last!.time : all.last!.time
            let from = number(arguments["last_minutes"]).map { max(0, end - $0 * 60) } ?? number(arguments["from_minute"]).map { $0 * 60 }
            let lines = call.lines(from: from, to: number(arguments["to_minute"]).map { $0 * 60 })
            let source = call.isTranscribed ? "the engine's transcript, with the names"
                : "live captions: \"You\" is the person recording, the others have the name the screen marked while they spoke, otherwise \"Call\"; some words may be wrong"
            var body = lines.map { "[\(clock($0.time))] \($0.shownSpeaker): \($0.text)" }
            var cut = false
            while body.count > 1, body.reduce(0, { $0 + $1.count + 1 }) > 80_000 {
                body.removeFirst()
                cut = true
            }
            let header = "\(which.prefix(1).uppercased() + which.dropFirst()), \(source). \(lines.count == 1 ? "1 line" : "\(lines.count) lines")."
                + (cut ? " The oldest were cut for length: use from_minute and to_minute to read them." : "")
            return text(lines.isEmpty ? "\(header)\nNo lines in that range." : header + "\n\n" + body.joined(separator: "\n"))

        case "search":
            guard let query = arguments["text"] as? String, !query.trimmingCharacters(in: .whitespaces).isEmpty else {
                return text("The text to look for is missing.", error: true)
            }
            let hits = call.search(query)
            guard !hits.isEmpty else { return text("\"\(query)\" does not come up in what was said (\(which)).") }
            let blocks = hits.map { group in group.map { "[\(clock($0.time))] \($0.shownSpeaker): \($0.text)" }.joined(separator: "\n") }
            return text("\"\(query)\", \(hits.count == 1 ? "1 time" : "\(hits.count) times") (\(which)):\n\n" + blocks.joined(separator: "\n---\n"))

        case "screen":
            guard let frame = call.frame(at: number(arguments["minute"]).map { $0 * 60 }) else {
                return text("This recording has no pictures of the screen (recorded as audio only).")
            }
            guard let data = screenJPEG(frame.url) else { return text("Can't read \(frame.url.path).", error: true) }
            return ["content": [
                ["type": "text", "text": "Screen at \(clock(frame.time)) from the start (\(which); \(frame.count) pictures in the call)."],
                ["type": "image", "data": data.base64EncodedString(), "mimeType": "image/jpeg"],
            ]]

        case "add_point":
            guard let point = arguments["text"] as? String, !point.trimmingCharacters(in: .whitespaces).isEmpty else {
                return text("The text of the point is missing.", error: true)
            }
            guard call.inProgress else {
                return text("No call is being recorded now: the point would have no note to end up in.", error: true)
            }
            do {
                try call.addPoint(point, now: now())
                return text("Added to the points for the note: \"\(point)\". The note, once the call is over, will take it into account.")
            } catch {
                return text("Can't write the point: \(error.localizedDescription)", error: true)
            }

        default:
            return text("Unknown tool: \(name)", error: true)
        }
    }
}
