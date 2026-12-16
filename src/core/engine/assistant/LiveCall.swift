import Foundation

/// A line said during the call, as the live captions wrote it: who ("Tu", "Call") and when (seconds from the start).
/// After the call the engine's transcript gives the same lines with the names.
public struct CaptionLine: Codable, Equatable, Sendable {
    public var time: Double
    /// As stored: "Tu" is the recorder (the app writes it so, and the recordings made before have it), "Call" the others
    public var speaker: String
    public var text: String

    /// The speaker as an assistant reads it: "You" for the recorder
    public var shownSpeaker: String { speaker == "Tu" ? "You" : speaker }

    public init(time: Double, speaker: String, text: String) {
        self.time = time
        self.speaker = speaker
        self.text = text
    }
}

extension MeetingPackage {
    /// The live captions, a line each time one is final
    public var captionsURL: URL { folder.appendingPathComponent("sottotitoli.jsonl") }
    /// Points for the note added by an assistant during the call. punti.md is the user's: the app writes it as they type.
    public var assistantPointsURL: URL { folder.appendingPathComponent("punti-da-claude.md") }
}

/// The recording in progress, as the app announces it: written at the start, removed at the stop. How the
/// assistants (`notchscribe-engine mcp`) know which call is on, without talking to the app.
public struct CurrentRecording: Codable, Equatable, Sendable {
    public var folder: String
    public var started: Date

    public init(folder: String, started: Date) {
        self.folder = folder
        self.started = started
    }

    public static var url: URL { notchscribeSupportFolder.appendingPathComponent("registrazione-in-corso.json") }

    public static func load(from url: URL = url) -> CurrentRecording? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: url)).flatMap { try? decoder.decode(CurrentRecording.self, from: $0) }
    }

    public func save(to url: URL = url) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    public static func clear(at url: URL = url) {
        try? FileManager.default.removeItem(at: url)
    }
}

/// "12:34", or "1:02:03" past the hour.
public func clock(_ seconds: Double) -> String {
    let total = max(0, Int(seconds))
    let (hours, minutes, rest) = (total / 3600, total % 3600 / 60, total % 60)
    return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%02d:%02d", minutes, rest)
}

/// What an assistant can read of a call while it happens, and of the last one afterwards: what has been said, the
/// screen, the moments marked, the points for the note. What `notchscribe-engine mcp` gives Claude.
public struct LiveCall: Sendable {
    public let package: MeetingPackage
    /// Being recorded now
    public let inProgress: Bool

    public init(package: MeetingPackage, inProgress: Bool) {
        self.package = package
        self.inProgress = inProgress
    }

    /// The call being recorded; without one, the last recording of the app in `recordings`. A recording the app
    /// announced but that has not been written for two minutes (the app stopped badly) counts as finished.
    public static func current(recordings: URL, announced: CurrentRecording? = CurrentRecording.load(), now: Date = Date()) -> LiveCall? {
        if let announced {
            let folder = URL(fileURLWithPath: announced.folder)
            if MeetingPackage.isPackage(folder) {
                return LiveCall(package: MeetingPackage(folder: folder), inProgress: lastWrite(in: folder).map { now.timeIntervalSince($0) < 120 } ?? false)
            }
        }
        let folders = ((try? FileManager.default.contentsOfDirectory(at: recordings, includingPropertiesForKeys: nil)) ?? [])
            .filter(MeetingPackage.isPackage)
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        return folders.first.map { LiveCall(package: MeetingPackage(folder: $0), inProgress: false) }
    }

    private static func lastWrite(in folder: URL) -> Date? {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            .max()
    }

    private var engineTranscript: String? {
        try? String(contentsOf: package.folder.appendingPathComponent("transcript.md"), encoding: .utf8)
    }

    /// The engine's transcript is there (the call is over and transcribed): names and the right words
    public var isTranscribed: Bool { engineTranscript.map { TranscriptFormat.heading(TranscriptFormat.transcript, in: $0) != nil } ?? false }

    /// What has been said, in order: the engine's transcript when there is one, otherwise the live captions, where
    /// a "Call" line takes the name of who the screen marked as speaking while it was said, when it marked someone.
    public func lines() -> [CaptionLine] {
        if let engine = engineTranscript, isTranscribed { return Self.transcriptLines(engine) }
        let samples = screenSamples()
        let recorder = (try? package.readInfo())?.recorder
        return MeetingPackage.readLines(CaptionLine.self, from: package.captionsURL).sorted { $0.time < $1.time }.map { line in
            // A caption is written when the phrase ends: the phrase was said in the seconds before
            guard line.speaker == "Call",
                  let name = Self.screenName(samples, from: line.time - 8, to: line.time + 1, excluding: recorder) else { return line }
            return CaptionLine(time: line.time, speaker: name, text: line.text)
        }
    }

    /// Who Teams or Meet marked as speaking, every 2 seconds (no name: nobody marked).
    private func screenSamples() -> [SpeakingSample] {
        MeetingPackage.readLines(SpeakingSample.self, from: package.speakingURL).sorted { $0.time < $1.time }
    }

    /// The name the screen marked most between two moments; nil when it marked nobody. For a line of the call's
    /// audio the recorder is left out: their voice is on the microphone, so the screen marking them there is a
    /// moment they spoke over the others.
    public static func screenName(_ samples: [SpeakingSample], from: Double, to: Double, excluding recorder: String? = nil) -> String? {
        let counts = samples.filter { $0.time >= from && $0.time <= to }.compactMap(\.name)
            .filter { name in recorder.map { !sameName(name, $0) } ?? true }
            .reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        return counts.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }?.key
    }

    /// Who is speaking now: the person the screen marks (it looks every 2 seconds), or the recorder when the last
    /// words came from their microphone; with the last lines said.
    public func speakingNow(now: Date = Date()) -> String {
        guard inProgress, let started = (try? package.readInfo())?.started else {
            return "No call is being recorded right now."
        }
        let elapsed = now.timeIntervalSince(started)
        let lastNamed = screenSamples().last { $0.name != nil }
        let said = lines()
        let recent = said.filter { $0.time >= elapsed - 30 }
        var answer: String
        if let lastNamed, let name = lastNamed.name, elapsed - lastNamed.time < 6 {
            answer = "\(name) is speaking now: Teams or Meet marks them as \"speaking\"."
        } else if let last = said.last, last.speaker == "Tu", elapsed - last.time < 12 {
            answer = "You are probably speaking: the last words come from your microphone (at \(clock(last.time)))."
        } else if let lastNamed, let name = lastNamed.name {
            answer = "Right now the screen marks nobody: the last one marked is \(name), \(Int(elapsed - lastNamed.time)) seconds ago."
        } else {
            answer = "The screen never marked who is speaking in this call (window hidden, a two-person Teams call, or an app without tiles)."
        }
        // The last 30 seconds; in a pause, the last two lines all the same
        let shown = recent.isEmpty ? Array(said.suffix(2)) : recent
        if !shown.isEmpty {
            answer += "\n\n" + (recent.isEmpty ? "Last phrases:" : "Last 30 seconds:") + "\n"
                + shown.map { "[\(clock($0.time))] \($0.shownSpeaker): \($0.text)" }.joined(separator: "\n")
        }
        return answer
    }

    /// The lines of the engine's "## Transcript": `**Name** [01:02 → 01:10]` then `: text`.
    public static func transcriptLines(_ engine: String) -> [CaptionLine] {
        guard let start = TranscriptFormat.heading(TranscriptFormat.transcript, in: engine) else { return [] }
        let section = engine[start.upperBound...].components(separatedBy: "\n## ").first ?? ""
        let header = try! NSRegularExpression(pattern: #"^\*\*(.+?)\*\*\s*\[([\d:]+)"#)
        var result: [CaptionLine] = []
        var current: (speaker: String, time: Double)?
        for line in section.components(separatedBy: "\n") {
            if let match = header.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let name = Range(match.range(at: 1), in: line), let time = Range(match.range(at: 2), in: line) {
                let parts = line[time].split(separator: ":").compactMap { Double($0) }
                current = (String(line[name]), parts.reduce(0) { $0 * 60 + $1 })
            } else if line.hasPrefix(": "), let current {
                result.append(CaptionLine(time: current.time, speaker: current.speaker, text: String(line.dropFirst(2))))
            }
        }
        return result
    }

    /// The lines between two moments (seconds from the start; nil: from the start, up to now).
    public func lines(from: Double?, to: Double?) -> [CaptionLine] {
        lines().filter { $0.time >= (from ?? 0) && $0.time <= (to ?? .infinity) }
    }

    /// The lines where `query` is said (case and accents do not count; failing the whole phrase, all its words),
    /// each with the line before and the one after.
    public func search(_ query: String, limit: Int = 30) -> [[CaptionLine]] {
        let fold = { (text: String) in text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let all = lines()
        let phrase = fold(query).trimmingCharacters(in: .whitespaces)
        guard !phrase.isEmpty else { return [] }
        var hits = all.indices.filter { fold(all[$0].text).contains(phrase) }
        if hits.isEmpty {
            let words = phrase.split(separator: " ").map(String.init).filter { $0.count > 2 }
            hits = words.isEmpty ? [] : all.indices.filter { index in words.allSatisfy { fold(all[index].text).contains($0) } }
        }
        return hits.prefix(limit).map { Array(all[max(0, $0 - 1)...min(all.count - 1, $0 + 1)]) }
    }

    /// The screenshot shown at `seconds` from the start (the last one before it; nil: the latest), with its time,
    /// and how many times the screen changed in the call.
    public func frame(at seconds: Double?) -> (url: URL, time: Double, count: Int)? {
        let frames = MeetingPackage.readLines(FrameEntry.self, from: package.framesURL).sorted { $0.time < $1.time }
        let chosen = seconds.map { moment in frames.last { $0.time <= moment } ?? frames.first } ?? frames.last
        guard let frame = chosen ?? nil else { return nil }
        return (package.folder.appendingPathComponent(frame.file), frame.time, frames.count)
    }

    /// A short summary of the call: when, how long, which meeting and project, who was on screen, the moments
    /// marked and the points for the note.
    public func summary(map: ProjectMap?, now: Date = Date()) -> String {
        let info = try? package.readInfo()
        let started = info?.started
        let said = lines()
        let time = DateFormatter()
        time.dateFormat = "HH:mm"
        var parts: [String] = []
        let length = inProgress ? started.map { now.timeIntervalSince($0) } : said.last?.time
        if inProgress {
            parts.append("Call being recorded for \(length.map { "\(Int($0 / 60)) minutes" } ?? "a short while")\(started.map { ", started at \(time.string(from: $0))" } ?? "").")
        } else {
            let day = DateFormatter()
            day.dateFormat = "yyyy-MM-dd HH:mm"
            parts.append("No call is being recorded right now: this is the last one recorded\(started.map { ", on \(day.string(from: $0))" } ?? "")\(length.map { ", about \(Int($0 / 60)) minutes long" } ?? "").")
        }
        struct Speaking: Decodable { let name: String? }
        let people = MeetingPackage.readLines(Speaking.self, from: package.speakingURL).compactMap(\.name)
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let windows = info?.meetingWindowTitles ?? []
        let context = map.map { callContext(map: $0, titles: meetingTitles(fromWindowTitles: windows), people: people) }
        if let meeting = context?.meeting { parts.append("Teams meeting: \(fullMeetingTitle(meeting, windowTitles: windows)).") }
        if let project = context?.project { parts.append("Project (from the vault's project map): \(project.name)\(project.client.isEmpty ? "" : ", client \(project.client)").") }
        if !people.isEmpty { parts.append("People Teams or Meet marked while they spoke: \(people.joined(separator: ", ")).") }
        if let preset = info?.preset { parts.append("Recording: \(preset).") }
        parts.append(isTranscribed ? "The engine's full transcript is ready (with the names)."
            : said.isEmpty ? "No captions saved (captions turned off, or the call has just started)."
            : "Live captions: \(said.count) lines, the last at \(clock(said.last!.time)). \"You\" is the person recording, \"Call\" the others.")
        let frames = frame(at: nil)
        parts.append(frames.map { "Screen: \($0.count) pictures, the last at \(clock($0.time))." } ?? "No pictures of the screen (audio-only recording).")
        let markers = MeetingPackage.readLines(MarkerEntry.self, from: package.markersURL)
        if !markers.isEmpty {
            parts.append("Marked moments ⭐: " + markers.map { "\(clock($0.time))\($0.note.map { " (\($0))" } ?? "")" }.joined(separator: ", ") + ".")
        }
        for (file, who) in [("punti.md", "from the person recording"), (package.assistantPointsURL.lastPathComponent, "added by the assistants")] {
            let text = (try? String(contentsOf: package.folder.appendingPathComponent(file), encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !text.isEmpty { parts.append("Points for the note \(who):\n\(text)") }
        }
        parts.append("Folder: \(package.folder.path)")
        return parts.joined(separator: "\n")
    }

    /// Adds a point for the note, from an assistant: the note made after the call takes it into account.
    public func addPoint(_ text: String, now: Date = Date()) throws {
        let time = DateFormatter()
        time.dateFormat = "HH:mm"
        let line = "- \(text.trimmingCharacters(in: .whitespacesAndNewlines)) (at \(time.string(from: now)))\n"
        let url = package.assistantPointsURL
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(line.utf8))
        } else {
            try line.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
