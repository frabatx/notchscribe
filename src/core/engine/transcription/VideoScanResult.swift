public struct VideoScanResult: Sendable {
    public var frames: [Frame]
    public var speaking: [SpeakingSample]
    /// People whose name stayed on screen for a good part of the call (window title, tile labels)
    public var participants: [String]
    /// Every person's name read on screen at least once, used to complete names Teams cut short
    public var namesSeen: [String]

    public init(frames: [Frame], speaking: [SpeakingSample], participants: [String] = [], namesSeen: [String] = []) {
        self.frames = frames
        self.speaking = speaking
        self.participants = participants
        self.namesSeen = namesSeen
    }
}

/// Count a name once per screenshot, even if it is both the window title and a tile.
/// Chat lists often appear just before joining and just after leaving a Teams call.
public struct ScreenParticipants {
    private var sightings: [String: Int] = [:]
    private var inCall = Set<String>()
    private var sinceLastControls = Set<String>()
    private var frames = 0
    private var callFrames = 0

    public init() {}

    public mutating func observe(people: [String], lines: [String]) {
        frames += 1
        let names = Set(people)
        for name in names { sightings[name, default: 0] += 1 }
        if callFrames > 0 { sinceLastControls.formUnion(names) }
        let labels = Set(lines.map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        guard !labels.isDisjoint(with: ["leave", "abbandona", "esci"]),
              !labels.isDisjoint(with: ["share", "condividi", "mic", "microfono", "camera", "videocamera"]),
              !labels.isDisjoint(with: ["people", "persone", "partecipanti", "raise", "alza", "reazioni", "react"])
        else { return }
        callFrames += 1
        inCall.formUnion(sinceLastControls)
        sinceLastControls.removeAll(keepingCapacity: true)
        inCall.formUnion(names)
    }

    public var namesSeen: [String] { sightings.keys.sorted() }

    public var participants: [String] {
        let minimum = max(2, frames / 4)
        let recurring = sightings.filter { $0.value >= minimum }.keys
        // Keep all plausible people in a group. One glance at the toolbar is not
        // enough to rule out other participants when the controls auto-hide.
        return recurring.filter { callFrames < 2 || inCall.contains($0) }.sorted()
    }
}
