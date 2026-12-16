import Foundation

/// What the app has to tell, in one list in the panel ("Notifications") instead of lines popping up over it: a
/// problem during a recording, a note that failed, a check that didn't run. Kept in notifiche.json, so what happened
/// while the panel was closed is still there after a restart.
public struct Notice: Codable, Identifiable, Equatable, Sendable {
    /// Something to do with it, as a button
    public enum Action: String, Codable, Sendable {
        /// Shows the recording's folder
        case showRecording
        /// Writes the note again
        case retryNote
        /// Transcribes the recording again
        case retryTranscript
    }

    public var id: UUID
    public var date: Date
    public var title: String
    public var detail: String?
    /// The recording it is about
    public var folder: String?
    public var action: Action?
    /// A problem (something went wrong) or just news (the call's audio is back)
    public var problem: Bool
    public var read: Bool
    /// How many times the same thing happened (one line, not ten)
    public var count: Int

    public init(
        id: UUID = UUID(), date: Date = Date(), title: String, detail: String? = nil, folder: String? = nil,
        action: Action? = nil, problem: Bool = true, read: Bool = false, count: Int = 1
    ) {
        self.id = id
        self.date = date
        self.title = title
        self.detail = detail
        self.folder = folder
        self.action = action
        self.problem = problem
        self.read = read
        self.count = count
    }
}

public enum NoticeList {
    /// At most this many, the newest
    public static let limit = 60
    /// Older ones go
    public static let keepDays = 30.0
    /// The same notice again within this time joins the one already there
    public static let mergeWindow: TimeInterval = 3600

    /// `notice` first in the list: the same one (title, detail and recording) still unread or recent joins it,
    /// moves to the top and counts once more; the list is cut to the limit and to the last 30 days.
    public static func adding(_ notice: Notice, to list: [Notice], now: Date = Date()) -> [Notice] {
        var list = list
        var new = notice
        if let index = list.firstIndex(where: {
            $0.title == notice.title && $0.detail == notice.detail && $0.folder == notice.folder
                && (!$0.read || notice.date.timeIntervalSince($0.date) < mergeWindow)
        }) {
            new.id = list[index].id
            new.count = list[index].count + 1
            list.remove(at: index)
        }
        return pruned([new] + list, now: now)
    }

    /// A message of the app as title and detail: the first sentence, then the rest.
    public static func parts(of message: String) -> (title: String, detail: String?) {
        guard let end = message.range(of: ". ") else { return (message, nil) }
        let rest = message[end.upperBound...].trimmingCharacters(in: .whitespaces)
        return (String(message[..<end.lowerBound]), rest.isEmpty ? nil : rest)
    }

    public static func pruned(_ list: [Notice], now: Date = Date()) -> [Notice] {
        Array(list.filter { now.timeIntervalSince($0.date) < keepDays * 86400 }.prefix(limit))
    }

    public static func load(from url: URL) -> [Notice] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return pruned((try? decoder.decode([Notice].self, from: data)) ?? [])
    }

    public static func save(_ list: [Notice], to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(list).write(to: url, options: .atomic)
    }
}

/// The call's sound during a recording: whether it stopped arriving while a call app holds the microphone.
public struct CallAudioWatch: Sendable {
    /// Without any sound from the call for this long, while a call is on: something is wrong (a pause in the
    /// talk is shorter, and Teams sends its sound, silent too, for the whole call)
    public static let silence: TimeInterval = 120

    private var lastCount = 0
    private var lastChange: Date
    public private(set) var missing = false

    public init(start: Date = Date()) {
        lastChange = start
    }

    public enum Change: Equatable, Sendable { case none, stopped, back }

    /// `count`: the call's audio buffers received so far; `callOn`: a call app holds the microphone.
    public mutating func update(count: Int, callOn: Bool, now: Date = Date()) -> Change {
        // A new piece of the recording (macOS stopped it and it started again) counts from zero
        if count < lastCount {
            lastCount = count
            return .none
        }
        if count != lastCount {
            lastCount = count
            lastChange = now
            if missing {
                missing = false
                return .back
            }
            return .none
        }
        guard !missing, callOn, now.timeIntervalSince(lastChange) >= Self.silence else {
            if !callOn { lastChange = now }
            return .none
        }
        missing = true
        return .stopped
    }
}
