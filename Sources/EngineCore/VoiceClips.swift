import Foundation

/// A stretch of a recording to listen to, in seconds from its start.
public struct VoiceClip: Equatable, Sendable {
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }

    public var duration: Double { end - start }
}

/// Where to hear a voice before naming it: its longest turns first (the clearest), each cut to `longest` seconds,
/// at most `limit` of them. Turns shorter than a second are only a word: they come last, if nothing else is there.
public func voiceClips(_ turns: [SpeakerTurn], label: String, longest: Double = 10, limit: Int = 5) -> [VoiceClip] {
    let own = turns.filter { $0.speaker == label && $0.end > $0.start }
        .sorted { ($0.end - $0.start, -$0.start) > ($1.end - $1.start, -$1.start) }
    let clear = own.filter { $0.end - $0.start >= 1 }
    return (clear.isEmpty ? own : clear).prefix(limit).map { turn in
        VoiceClip(start: turn.start, end: min(turn.end, turn.start + longest))
    }
}

/// Listen to the first clip of every voice before moving on to the second ones.
package struct VoiceClipOrder {
    private var positions: [String: Int] = [:]

    package init() {}

    package mutating func next(group: String, clips: [[VoiceClip]]) -> (voice: Int, clip: VoiceClip)? {
        let count = clips.reduce(0) { $0 + $1.count }
        guard count > 0 else { return nil }
        let position = (positions[group] ?? 0) % count
        positions[group] = position + 1
        var remaining = position
        for index in 0..<(clips.map(\.count).max() ?? 0) {
            for voice in clips.indices where clips[voice].indices.contains(index) {
                if remaining == 0 { return (voice, clips[voice][index]) }
                remaining -= 1
            }
        }
        return nil
    }
}
