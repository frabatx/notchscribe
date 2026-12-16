import Foundation

/// A new request for the same folder gets its own identity. Late progress, errors
/// and results from an earlier request cannot change its replacement.
package struct RecordingJob: Identifiable, Equatable, Sendable {
    package enum Kind: Equatable, Sendable { case transcribe, draft }

    package let id = UUID()
    package let folder: URL
    package let kind: Kind
    package fileprivate(set) var step = "Queued"
    package fileprivate(set) var failure: String?
    package fileprivate(set) var note = true
    package var title: String { Self.title(of: folder) }

    /// "11/9 09:31" from a recording's folder ("2026-11-09 09-31-26").
    package static func title(of folder: URL) -> String {
        let name = folder.lastPathComponent
        let parts = name.split(separator: " ")
        guard parts.count == 2 else { return name }
        let day = parts[0].split(separator: "-"), time = parts[1].split(separator: "-")
        guard day.count == 3, time.count >= 2, let dayNumber = Int(day[2]), let month = Int(day[1]) else { return name }
        return "\(month)/\(dayNumber) \(time[0]):\(time[1])"
    }
}

/// The panel displays pending jobs. Failed jobs stay available for retry in Notifications.
package struct RecordingJobs: Sendable {
    private var items: [RecordingJob] = []

    package init() {}

    package var pending: [RecordingJob] { items.filter { $0.failure == nil } }
    package var next: RecordingJob? { items.first { $0.failure == nil } }

    package func job(for folder: URL) -> RecordingJob? {
        items.first { MeetingPackage.sameFolder($0.folder, folder) }
    }

    package mutating func enqueue(_ folder: URL, _ kind: RecordingJob.Kind) -> Bool {
        if let old = job(for: folder) {
            guard old.failure != nil else { return false }
            remove(folder)
        }
        items.append(RecordingJob(folder: folder, kind: kind))
        return true
    }

    package mutating func remove(_ folder: URL) {
        items.removeAll { MeetingPackage.sameFolder($0.folder, folder) }
    }

    /// Skipping the note leaves a transcription running. A draft can be cancelled outright.
    package mutating func skipNote(_ folder: URL) -> RecordingJob.Kind? {
        guard let i = items.firstIndex(where: { MeetingPackage.sameFolder($0.folder, folder) && $0.failure == nil }) else { return nil }
        switch items[i].kind {
        case .transcribe:
            items[i].note = false
            return .transcribe
        case .draft:
            items.remove(at: i)
            return .draft
        }
    }

    private func index(of job: RecordingJob) -> Int? {
        items.firstIndex { $0.id == job.id && $0.failure == nil }
    }

    package mutating func progress(_ job: RecordingJob, _ step: String) {
        guard let i = index(of: job) else { return }
        items[i].step = step
    }

    package mutating func fail(_ job: RecordingJob, message: String) -> Bool {
        guard let i = index(of: job) else { return false }
        items[i].failure = message
        return true
    }

    package enum TranscriptResult { case ignored, complete, draft }

    /// Consult the current choice, as the user may have pressed "No note" during transcription.
    package mutating func finishTranscript(_ job: RecordingJob, wantsNote: Bool) -> TranscriptResult {
        guard job.kind == .transcribe, let i = index(of: job) else { return .ignored }
        if items[i].note && wantsNote {
            items[i] = RecordingJob(folder: job.folder, kind: .draft, step: "Queued for the note")
            return .draft
        }
        items.remove(at: i)
        return .complete
    }

    package mutating func finishDraft(_ job: RecordingJob) -> Bool {
        guard job.kind == .draft, let i = index(of: job) else { return false }
        items.remove(at: i)
        return true
    }
}
