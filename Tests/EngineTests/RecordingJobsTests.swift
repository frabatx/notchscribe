import EngineCore
import Foundation
import Testing

@Suite struct RecordingJobsTests {
    private let first = URL(fileURLWithPath: "/sample/2026-12-10 09-31-26")
    private let second = URL(fileURLWithPath: "/sample/second")

    @Test func alternatePathsDoNotDuplicateWork() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let recording = home.appendingPathComponent("first", isDirectory: true)
        let link = home.appendingPathComponent("alias", isDirectory: true)
        try FileManager.default.createDirectory(at: recording, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: recording)
        let fileSpelling = URL(fileURLWithPath: recording.path, isDirectory: false)
        #expect(MeetingPackage.sameFolder(recording, fileSpelling))
        #expect(MeetingPackage.sameFolder(link, recording))
        #expect(!MeetingPackage.sameFolder(second, recording))
        var queue = RecordingJobs()
        #expect(queue.enqueue(recording, .draft) == true)
        #expect(queue.enqueue(link, .draft) == false)
        #expect(queue.skipNote(fileSpelling) == .draft)
        #expect(queue.next == nil)
    }

    @Test func oneRecordingOwnsItsPlaceThroughDrafting() throws {
        var queue = RecordingJobs()
        #expect(queue.enqueue(first, .transcribe) == true)
        #expect(queue.enqueue(first, .draft) == false)
        #expect(queue.enqueue(second, .transcribe) == true)
        let job = try #require(queue.next)
        #expect(job.title == "12/10 09:31")
        #expect(queue.finishTranscript(job, wantsNote: true) == .draft)
        let draft = try #require(queue.next)
        #expect(draft.folder == first)
        #expect(draft.kind == .draft)
        queue.progress(job, "Late transcription progress")
        #expect(queue.next?.step == "Queued for the note")
        #expect(queue.finishDraft(draft) == true)
        #expect(queue.next?.folder == second)
    }

    @Test func skippingTheNoteFinishesTranscription() throws {
        var queue = RecordingJobs()
        #expect(queue.enqueue(first, .transcribe) == true)
        let job = try #require(queue.next)
        #expect(queue.skipNote(first) == .transcribe)
        #expect(queue.next?.note == false)
        #expect(queue.finishTranscript(job, wantsNote: true) == .complete)
        #expect(queue.next == nil)
        #expect(queue.enqueue(first, .transcribe) == true)
        let again = try #require(queue.next)
        #expect(queue.finishTranscript(again, wantsNote: false) == .complete)
        #expect(queue.next == nil)
    }

    @Test func cancelledDraftCannotChangeANewRequestForTheSameRecording() throws {
        var queue = RecordingJobs()
        #expect(queue.enqueue(first, .draft) == true)
        let cancelled = try #require(queue.next)
        #expect(queue.skipNote(first) == .draft)
        #expect(queue.enqueue(first, .draft) == true)
        let replacement = try #require(queue.next)
        #expect(queue.fail(cancelled, message: "Too late") == false)
        #expect(queue.finishDraft(cancelled) == false)
        #expect(queue.next == replacement)
        #expect(queue.finishDraft(replacement) == true)
    }

    @Test func failedJobsStayAvailableWithoutBlockingTheQueue() throws {
        var queue = RecordingJobs()
        #expect(queue.enqueue(first, .transcribe) == true)
        #expect(queue.enqueue(second, .draft) == true)
        let failed = try #require(queue.next)
        #expect(queue.fail(failed, message: "Failure") == true)
        #expect(queue.pending.map(\.folder) == [second])
        #expect(queue.job(for: first)?.failure == "Failure")
        #expect(queue.skipNote(first) == nil)
        #expect(queue.enqueue(first, .transcribe) == true)
        #expect(queue.pending.map(\.folder) == [second, first])
        #expect(queue.finishTranscript(failed, wantsNote: true) == .ignored)
        #expect(queue.job(for: first)?.kind == .transcribe)
    }
}
