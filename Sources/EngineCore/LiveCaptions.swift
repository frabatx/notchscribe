import Foundation

/// A live line keeps its identity while the recognizer revises its words.
package struct LiveLine: Identifiable, Equatable, Sendable {
    package let id = UUID()
    package let speaker: String
    package var text: String
    package var isFinal: Bool
    package let start: Double
    package var name: String?

    package init(speaker: String, text: String, isFinal: Bool, start: Double, name: String? = nil) {
        self.speaker = speaker
        self.text = text
        self.isFinal = isFinal
        self.start = start
        self.name = name
    }

    /// "Tu" is the label stored on disk.
    package var shownAs: String { name ?? (speaker == "Tu" ? "You" : speaker) }
}

/// The panel retains eight lines and a minute of speaker readings.
/// A resumed capture starts new lines but belongs to the same meeting.
package struct LiveCaptions: Sendable {
    package var lines: [LiveLine] = []
    private var samples: [SpeakingSample] = []

    package init() {}

    package mutating func receive(_ text: String, from speaker: String, isFinal: Bool, at now: Double, recorder: String) {
        let index: Int
        if let open = lines.lastIndex(where: { $0.speaker == speaker && !$0.isFinal }) {
            lines[open].text = text
            lines[open].isFinal = isFinal
            index = open
        } else {
            // Recognition trails the first words by about two seconds.
            lines.append(LiveLine(speaker: speaker, text: text, isFinal: isFinal, start: max(0, now - 2)))
            index = lines.count - 1
        }
        nameCallLine(at: index, until: now, recorder: recorder)
        if lines.count > 8 { lines.removeFirst(lines.count - 8) }
    }

    package mutating func observe(_ sample: SpeakingSample, recorder: String) {
        samples.append(sample)
        samples.removeAll { $0.time < sample.time - 60 }
        for index in lines.indices where !lines[index].isFinal {
            nameCallLine(at: index, until: sample.time, recorder: recorder)
        }
    }

    private mutating func nameCallLine(at index: Int, until end: Double, recorder: String) {
        guard lines[index].speaker == "Call" else { return }
        if let name = LiveCall.screenName(samples, from: lines[index].start, to: end + 1, excluding: recorder) {
            lines[index].name = name
        }
    }
}
