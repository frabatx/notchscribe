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
