import EngineCore
import Foundation

/// A session owns all pieces of a recording, including the one being opened after an interruption.
/// Only the host knows how to display a preview, route captions or use the system trash.
@MainActor
package final class RecordingSession<Preview> {
    package enum SessionError: Error { case alreadyRecording }
    package typealias Recorder = any MeetingRecorder<Preview>
    private let service: any CaptureService<Preview>
    private let trackingURL: URL
    private let trash: (URL) throws -> Void
    private var resumePolicy = ResumePolicy()
    private var resumeTask: Task<Void, Never>?
    private var resumingRecorder: Recorder?
    package private(set) var recorder: Recorder?
    package private(set) var starting = false
    package private(set) var part = 1
    package var resuming: Bool { resumeTask != nil }
    package var lowDiskSaid = false
    package var diskChecks = 0
    package var callAudio = CallAudioWatch()

    package init(service: any CaptureService<Preview>, trackingURL: URL = CurrentRecording.url,
                 trash: @escaping (URL) throws -> Void) {
        self.service = service
        self.trackingURL = trackingURL
        self.trash = trash
    }

    package func start(in root: URL, at started: Date, preset: Preset, recorderName: String,
                       open: (Recorder) async throws -> WindowsSeen) async throws -> Recorder {
        guard !starting, recorder == nil else { throw SessionError.alreadyRecording }
        starting = true
        defer { starting = false }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let folder = try Self.newRecordingFolder(in: root, named: formatter.string(from: started))
        let package = MeetingPackage(folder: folder)
        let next = service.makeRecorder(
            package: package, input: preset.captureInput, part: 1, startOffset: 0, microphoneOff: false)
        do {
            // MeetingRecorder.start(localeID:onCaption:) closes a failed start itself.
            let seen = try await open(next)
            do {
                var info = MeetingInfo(
                    title: "\(preset.name) \(formatter.string(from: started))", started: started,
                    recorder: recorderName, source: preset.source.rawValue, preset: preset.name,
                    headphones: preset.headphones, obsidianFolder: preset.obsidianFolder, windowTitles: seen.titles,
                    voiceLibrary: preset.recognizeVoices == true)
                info.callWindow = seen.callWindow
                // The preset by its id (names repeat and change) and its choice about the note, as it is now
                info.presetID = preset.id.uuidString
                info.writeNote = preset.writeNote
                try package.writeInfo(info)
            } catch {
                await next.stop()
                throw error
            }
        } catch {
            discardFailedStart(folder)
            throw error
        }
        recorder = next
        part = 1
        resumePolicy = ResumePolicy()
        lowDiskSaid = false
        diskChecks = 0
        callAudio = CallAudioWatch()
        try? CurrentRecording(folder: folder.path, started: started).save(to: trackingURL)
        return next
    }

    /// A new folder for a recording, never one already there (two starts in the same second, the hour repeated when
    /// daylight saving time ends): "<name> 2", "<name> 3"… The name stays the time, so the day is still read from it.
    private static func newRecordingFolder(in root: URL, named name: String) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for index in 1...99 {
            let folder = root.appendingPathComponent(index == 1 ? name : "\(name) \(index)")
            do {
                // Not intermediate: it fails when the folder (or a file with its name) is there already
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                return folder
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    /// The folder a failed start made: deleted when nothing was written in it, else moved to the Trash.
    private func discardFailedStart(_ folder: URL) {
        let manager = FileManager.default
        let files = manager.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])?.contains { item in
            (try? (item as? URL)?.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        } ?? true
        if files { try? trash(folder) } else { try? manager.removeItem(at: folder) }
    }

    package func setMicrophone(off: Bool) {
        recorder?.setMicrophone(off: off, record: true)
        // The current piece logs the change. The new one already needs the right switch position.
        resumingRecorder?.setMicrophone(off: off, record: false)
    }

    /// The host can join the pieces or discard the folder only once both recorders have drained.
    package func close() async {
        guard let recorder else { return }
        resumeTask?.cancel()
        await resumeTask?.value
        await recorder.stop()
        CurrentRecording.clear(at: trackingURL)
        self.recorder = nil
    }

    /// Read source and mute state after the delay so that changes made while waiting are respected.
    package func recover(
        byUser: Bool, reason: String, delay: Duration = .seconds(2),
        input: @escaping () -> (CaptureInput, Bool),
        open: @escaping (Recorder) async throws -> WindowsSeen,
        completed: @escaping (Result<RecordingPart, Error>) -> Void
    ) -> Bool {
        guard resumeTask == nil, let old = recorder, resumePolicy.allows(byUser: byUser) else { return false }
        resumeTask = Task {
            defer { resumeTask = nil }
            let stoppedAt = old.elapsed
            await old.stop()
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, recorder === old else { return }
            let piece = RecordingPart(part: part + 1, start: old.elapsed, stoppedAt: stoppedAt, reason: reason)
            let (source, muted) = input()
            let next = service.makeRecorder(package: old.package, input: source, part: piece.part,
                                            startOffset: piece.start, microphoneOff: muted)
            resumingRecorder = next
            defer { resumingRecorder = nil }
            do {
                _ = try await open(next)
                do {
                    try MeetingPackage.append(piece, to: old.package.partsURL)
                } catch {
                    // Without the offset this piece cannot be aligned with the previous one.
                    await next.stop()
                    throw error
                }
                part = piece.part
                guard !Task.isCancelled, recorder === old else {
                    await next.stop()
                    return
                }
                recorder = next
                completed(.success(piece))
            } catch {
                guard !Task.isCancelled, recorder === old else { return }
                completed(.failure(error))
            }
        }
        return true
    }
}
