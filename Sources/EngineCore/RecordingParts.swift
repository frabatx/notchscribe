import Foundation

/// A piece of a recording after the first: macOS stopped the capture in the middle of the call (e.g. to make room
/// on a nearly full disk) and the app started it again in the same folder, the times going on from the start.
public struct RecordingPart: Codable, Equatable, Sendable {
    public var part: Int
    /// When this piece starts, in seconds from the start of the recording
    public var start: Double
    /// When the piece before stopped
    public var stoppedAt: Double
    /// Why it stopped, as macOS said it
    public var reason: String

    public init(part: Int, start: Double, stoppedAt: Double, reason: String) {
        self.part = part
        self.start = start
        self.stoppedAt = stoppedAt
        self.reason = reason
    }
}

extension MeetingPackage {
    /// The pieces after the first, one line each (parti.jsonl)
    public var partsURL: URL { folder.appendingPathComponent("parti.jsonl") }
    /// Where the pieces of the tracks go once joined: kept, never deleted
    public var piecesFolder: URL { folder.appendingPathComponent("pezzi") }

    /// The microphone's file of a piece: mic.m4a for the first, mic-2.m4a, mic-3.m4a… after.
    public func micURL(part: Int) -> URL { part <= 1 ? micURL : folder.appendingPathComponent("mic-\(part).m4a") }
    public func callURL(part: Int) -> URL { part <= 1 ? callURL : folder.appendingPathComponent("call-\(part).m4a") }

    public func parts() -> [RecordingPart] {
        MeetingPackage.readLines(RecordingPart.self, from: partsURL).sorted { $0.part < $1.part }
    }
}

/// When to start a recording again by itself after macOS stopped it: never when the user stopped it (from the
/// system's screen recording indicator), and at most three times in two minutes, so a capture that cannot go on
/// does not start again and again.
public struct ResumePolicy: Sendable {
    private var times: [Date] = []

    public init() {}

    public mutating func allows(byUser: Bool, at now: Date = Date()) -> Bool {
        guard !byUser else { return false }
        times = times.filter { now.timeIntervalSince($0) < 120 }
        guard times.count < 3 else { return false }
        times.append(now)
        return true
    }
}
