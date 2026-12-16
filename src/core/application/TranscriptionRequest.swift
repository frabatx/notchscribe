import EngineCore
import Foundation

package struct TranscriptionRequest {
    package var media: URL
    package var outputBase: URL
    package var start: Double?
    package var stop: Double?
    package var speakers: Int?
    package var me = ProcessInfo.processInfo.environment["NOTCHSCRIBE_ME"] ?? (NoteLanguage.load() == .italian ? "Io" : "Me")
    package var interval = 2.0
    package var video = true
    package var voices = false
    package var force = false

    package init(media: URL, outputBase: URL? = nil) {
        self.media = media
        self.outputBase = outputBase ?? media.deletingLastPathComponent()
    }
}
