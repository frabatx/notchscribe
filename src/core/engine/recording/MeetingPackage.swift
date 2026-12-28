import Foundation

/// What the notch app knows about a recording, saved as meeting.json next to the audio.
public struct MeetingInfo: Codable, Sendable {
    public var title: String
    public var started: Date
    /// The person recording: their voice is on mic.m4a
    public var recorder: String
    /// "teams", "display" or "audio"
    public var source: String
    /// The preset's name when the recording started (two presets may share it, and it may be renamed since)
    public var preset: String
    /// The preset's id (`Preset.id`): it finds the preset again after a rename. nil in the recordings made before
    public var presetID: String?
    /// Whether the preset asked for the note after the transcript, when the recording started. nil in the
    /// recordings made before
    public var writeNote: Bool?
    /// With headphones the microphone hears only the recorder; without, it may echo the call
    public var headphones: Bool
    /// Obsidian folder for the note, relative to the vault (nil: decided from the content)
    public var obsidianFolder: String?
    /// Titles of the recorded app's windows at the start (in Teams, the meeting name or the participants)
    public var windowTitles: [String]?
    /// The Teams window recorded as the call's (its title), when notchscribe recognized it: it names the meeting
    public var callWindow: String?
    /// The preset asks to name voices from the voice library, and to teach it the voices named for sure
    public var voiceLibrary: Bool?
    /// The guide's example (a made-up call): its tasks do not go on the board
    public var example: Bool?

    public init(
        title: String, started: Date, recorder: String, source: String, preset: String, headphones: Bool,
        obsidianFolder: String?, windowTitles: [String]? = nil, voiceLibrary: Bool? = nil, example: Bool? = nil
    ) {
        self.title = title
        self.started = started
        self.recorder = recorder
        self.source = source
        self.preset = preset
        self.headphones = headphones
        self.obsidianFolder = obsidianFolder
        self.windowTitles = windowTitles
        self.voiceLibrary = voiceLibrary
        self.example = example
    }

    /// The window titles that name the meeting: the call's window when it was recognized, otherwise every Teams
    /// window seen (a chat open in the main window may name another meeting).
    public var meetingWindowTitles: [String] {
        callWindow.map { [teamsCallTitle($0)] } ?? windowTitles ?? []
    }

    /// Whether the note is written after the transcript, from the presets as they are now: a transcript that was not
    /// to reach the assistant must never reach it by mistake, so every doubt means no note ("Prepare the note" still
    /// asks for it by hand).
    /// - A recording with the preset's choice saved: that choice, and no note if its preset (found by id) says no now.
    /// - An older recording, with only the name: the presets with that name (or with the English name of an Italian
    ///   default, `formerNames`) must all want the note; none with that name means no note.
    public func writesNote(presets: [PresetSummary], formerNames: [String: String] = [:]) -> Bool {
        let byID = presetID.flatMap { id in presets.first { $0.id == id } }
        if let writeNote { return writeNote && (byID?.writeNote ?? true) }
        if let byID { return byID.writeNote }
        var named = presets.filter { $0.name == preset }
        if named.isEmpty, let english = formerNames[preset] { named = presets.filter { $0.name == english } }
        return !named.isEmpty && named.allSatisfy(\.writeNote)
    }
}

/// What `MeetingInfo.writesNote` needs of a preset of the app.
public struct PresetSummary: Sendable {
    public var id: String
    public var name: String
    public var writeNote: Bool

    public init(id: String, name: String, writeNote: Bool) {
        self.id = id
        self.name = name
        self.writeNote = writeNote
    }
}

/// A screenshot kept during the recording because the screen changed.
public struct FrameEntry: Codable, Sendable {
    public var time: Double
    public var file: String

    public init(time: Double, file: String) {
        self.time = time
        self.file = file
    }
}

/// A moment the recorder flagged with ⭐, with a few words of theirs if they wrote any ("budget!", "chiedere a Luca").
public struct MarkerEntry: Codable, Equatable, Sendable {
    public var time: Double
    public var note: String?

    public init(time: Double, note: String? = nil) {
        self.time = time
        self.note = note
    }
}

/// The recorder turned their microphone off (`off`) or on again: in between mic.m4a holds silence.
public struct MuteEntry: Codable, Equatable, Sendable {
    public var time: Double
    public var off: Bool

    public init(time: Double, off: Bool) {
        self.time = time
        self.off = off
    }
}

/// The stretches with the microphone off, from the switches; one still off at the end lasts until `end`.
public func mutedStretches(_ switches: [MuteEntry], until end: Double) -> [(start: Double, end: Double)] {
    var stretches: [(start: Double, end: Double)] = []
    var since: Double?
    for entry in switches.sorted(by: { $0.time < $1.time }) {
        if entry.off, since == nil {
            since = entry.time
        } else if !entry.off, let start = since {
            stretches.append((start, entry.time))
            since = nil
        }
    }
    if let since { stretches.append((since, max(end, since))) }
    return stretches
}

/// The folder the notch app writes and the engine reads. Times are seconds from the start of the recording.
///
/// ```
/// meeting.json   speaking.jsonl   frames.jsonl   markers.jsonl   muted.jsonl
/// mic.m4a        call.m4a         frames/frame_<seconds>.jpg
/// ```
public struct MeetingPackage: Sendable {
    /// A notification may use the original path and a directory listing its
    /// resolved spelling. The same recording can also arrive with a trailing slash.
    package static func sameFolder(_ a: URL, _ b: URL) -> Bool {
        a == b || a.resolvingSymlinksInPath().path == b.resolvingSymlinksInPath().path
    }

    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    public var infoURL: URL { folder.appendingPathComponent("meeting.json") }
    public var micURL: URL { folder.appendingPathComponent("mic.m4a") }
    public var callURL: URL { folder.appendingPathComponent("call.m4a") }
    public var framesFolder: URL { folder.appendingPathComponent("frames") }
    public var framesURL: URL { folder.appendingPathComponent("frames.jsonl") }
    public var speakingURL: URL { folder.appendingPathComponent("speaking.jsonl") }
    public var mutedURL: URL { folder.appendingPathComponent("muted.jsonl") }
    public var markersURL: URL { folder.appendingPathComponent("markers.jsonl") }

    /// A folder is a meeting package when it holds a meeting.json.
    public static func isPackage(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.appendingPathComponent("meeting.json").path)
    }

    public func readInfo() throws -> MeetingInfo {
        try Self.decoder.decode(MeetingInfo.self, from: Data(contentsOf: infoURL))
    }

    public func writeInfo(_ info: MeetingInfo) throws {
        try Self.encoder.encode(info).write(to: infoURL)
    }

    /// Appends one JSON line; the app writes as it goes, so a crash keeps everything up to that moment.
    public static func append<T: Encodable>(_ value: T, to url: URL) throws {
        var line = try JSONEncoder().encode(value)
        line.append(0x0A)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: url)
        }
    }

    /// Reads a JSON-lines file, skipping lines that do not parse (e.g. one cut short by a crash).
    public static func readLines<T: Decodable>(_ type: T.Type, from url: URL) -> [T] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(whereSeparator: \.isNewline).compactMap { try? JSONDecoder().decode(T.self, from: Data($0.utf8)) }
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
