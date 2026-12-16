import ApplicationCore
import EngineCore
import EngineMac
import Foundation

/// Owns the audio and its stop timer. The panel only needs the group and time.
@MainActor
final class VoicePlayer {
    private var order = VoiceClipOrder()
    private let audio: any AudioPlayback
    private var stopTask: Task<Void, Never>?

    init(audio: any AudioPlayback) {
        self.audio = audio
    }

    func playNext(in group: VoiceGroup, finished: @escaping @MainActor () -> Void) -> String? {
        guard let next = order.next(group: group.id, clips: group.voices.map(\.clips)) else { return nil }
        let voice = group.voices[next.voice]
        let clip = next.clip
        let package = MeetingPackage(folder: voice.folder)
        do {
            let url = voice.onMicrophone ? package.micURL : package.callURL
            guard try audio.play(url, from: max(clip.start - 0.2, 0)) else { return nil }
            stopTask = Task {
                try? await Task.sleep(for: .seconds(clip.duration + 0.4))
                guard !Task.isCancelled else { return }
                finished()
            }
            return (group.recordings.count > 1 ? VoiceGroup.when(voice.folder).prefix(5) + " · " : "") + clock(clip.start)
        } catch {
            AppLog.write("can't play \(voice.label): \(error.localizedDescription)")
            return nil
        }
    }

    func stop(resetOrder: Bool) {
        if resetOrder { order = VoiceClipOrder() }
        stopTask?.cancel()
        stopTask = nil
        audio.stop()
    }
}

extension AppModel {
    /// A second click stops playback. The naming dialog can ask for the next clip instead.
    func playVoices(_ group: VoiceGroup, again: Bool = false) {
        let wasPlaying = playingVoice == group.id
        stopVoice()
        guard !wasPlaying || again else { return }
        if let position = voicePlayer.playNext(in: group, finished: { [weak self] in self?.stopVoice() }) {
            playingVoice = group.id
            playingAt = position
        }
    }

    func stopVoice(resetOrder: Bool = false) {
        voicePlayer.stop(resetOrder: resetOrder)
        playingVoice = nil
        playingAt = nil
    }
}
