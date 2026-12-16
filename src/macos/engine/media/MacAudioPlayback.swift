import AVFoundation
import EngineCore

@MainActor
package final class MacAudioPlayback: AudioPlayback {
    private var audio: AVAudioPlayer?

    package init() {}

    package func play(_ url: URL, from seconds: Double) throws -> Bool {
        let player = try AVAudioPlayer(contentsOf: url)
        player.currentTime = seconds
        guard player.play() else { return false }
        audio = player
        return true
    }

    package func stop() {
        audio?.stop()
        audio = nil
    }
}
