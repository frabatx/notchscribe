import Foundation

/// A recognizer per track for the duration of one capture. A resumed
/// recording reuses the panel history but starts fresh recognizers.
@MainActor
final class CaptionSession {
    private var captioners: [LiveCaptioner] = []

    func start(
        for recorder: Recorder, localeID: String,
        receive: @escaping @MainActor (String, String, Bool) -> Void
    ) async {
        guard localeID != "off" else { return }
        let locale = Locale(identifier: localeID)
        for (speaker, assign) in [("Tu", { recorder.micCaptioner = $0 }), ("Call", { recorder.callCaptioner = $0 })]
            as [(String, (LiveCaptioner) -> Void)] {
            let captioner = LiveCaptioner()
            captioner.onText = { text, isFinal in
                Task { @MainActor in receive(text, speaker, isFinal) }
            }
            do {
                try await captioner.start(locale: locale)
                assign(captioner)
                captioners.append(captioner)
            } catch {
                // "Tu" is how the captions file names the recorder
                AppLog.write("live captions not available (\(speaker == "Tu" ? "You" : speaker)): \(error.localizedDescription)")
            }
        }
    }

    func stop() async {
        for captioner in captioners { await captioner.stop() }
        captioners = []
    }
}
