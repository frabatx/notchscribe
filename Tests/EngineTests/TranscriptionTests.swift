import ApplicationCore
import EngineCore
import Foundation
import Testing

struct TestWorkspace {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    func folders(_ environment: [String: String] = [:]) -> UserFolders {
        UserFolders(home: root, applicationSupport: root.appendingPathComponent("Support"),
                    recordings: root.appendingPathComponent("Media"), documents: root.appendingPathComponent("Docs"),
                    environment: environment)
    }
    func meeting() throws -> MeetingPackage {
        let folder = folders().recordings.appendingPathComponent("2026-01-03 14-50-00")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let package = MeetingPackage(folder: folder)
        var info = MeetingInfo(title: "Demo", started: Date(), recorder: "Host", source: "audio",
                               preset: "Demo", headphones: true, obsidianFolder: nil)
        info.writeNote = true
        try package.writeInfo(info)
        return package
    }
    func remove() { try? FileManager.default.removeItem(at: root) }
}

private struct SampleMedia: MediaProcessing, Transcriber, Diarizer {
    func extract(from media: URL, to wav: URL, start: Double?, stop: Double?) async throws -> Double {
        try Data([1]).write(to: wav)
        return (stop ?? 20) - (start ?? 0)
    }
    func scan(media: URL, from start: Double, duration: Double, interval: Double, outputDir: URL) async throws -> VideoScanResult {
        VideoScanResult(frames: [], speaking: [], participants: ["Guest"])
    }
    func readFrames(_ package: MeetingPackage) -> VideoScanResult { VideoScanResult(frames: [], speaking: []) }
    func transcribe(wav: URL) async throws -> [Word] {
        #expect(try Data(contentsOf: wav) == Data([1]))
        return [Word(text: "Hello", start: 0.1, end: 0.6)]
    }
    func diarize(wav: URL, speakers: Int?) async throws -> Diarization {
        throw CocoaError(.fileReadCorruptFile)
    }
}

private struct SampleStorage: VoiceStorage {
    let root: URL
    var libraryURL: URL { root.appendingPathComponent("library.json") }
    var unknownURL: URL { root.appendingPathComponent("unknown.json") }
    func updateLibrary<T>(_ change: (inout VoiceLibrary) throws -> T) throws -> T {
        var value = VoiceLibrary.load(from: libraryURL)
        let result = try change(&value)
        try value.save(to: libraryURL)
        return result
    }
    func updateUnknown<T>(_ change: (inout UnknownVoices) throws -> T) throws -> T {
        var value = UnknownVoices.load(from: unknownURL)
        let result = try change(&value)
        try value.save(to: unknownURL)
        return result
    }
}

@MainActor
@Suite struct TranscriptionTests {
    @Test func foldersAndRelativePaths() throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let folders = space.folders()
        let settings = Settings.defaults(in: folders)
        #expect(settings.recordingsFolder == folders.recordings.path)
        #expect(settings.notesFolder == folders.documents.appendingPathComponent("Note"))
        let note = folders.location("~/Docs/Note/Caffè.md")
        #expect(folders.displayPath(note) == "~/Docs/Note/Caffè.md")
        #expect(relativeFilePath(note, in: folders.notes) == "Caffè.md")
        #expect(relativeFilePath(folders.notes, in: folders.notes) == nil)
        #expect(relativeFilePath(folders.location("~/Docs/Note2/Test.md"), in: folders.notes) == nil)
        #expect(relativeFilePath(folders.notes.appendingPathComponent("../other"), in: folders.notes) == nil)
        try FileManager.default.createDirectory(at: folders.location("~/Compiti/backlog"), withIntermediateDirectories: true)
        #expect(folders.tasks.lastPathComponent == "Compiti")
        try FileManager.default.createDirectory(at: folders.location("~/Tasks/backlog"), withIntermediateDirectories: true)
        #expect(folders.tasks.lastPathComponent == "Tasks")
        let custom = space.folders(["NOTCHSCRIBE_TASKS": folders.location("~/Board").path,
                                    "NOTCHSCRIBE_VOICES": folders.location("~/Test.json").path])
        #expect(custom.tasks.lastPathComponent == "Board")
        #expect(custom.voices.lastPathComponent == "Test.json")
        try FileManager.default.createDirectory(at: folders.support, withIntermediateDirectories: true)
        try #"{"tasksFolder":"~/Configured","vaultFolder":"~/Vault"}"#.write(
            to: folders.settings, atomically: true, encoding: .utf8)
        #expect(SharedSettings.load(folders: custom).tasks == custom.tasks)
        #expect(SharedSettings.load(folders: folders).tasks == folders.location("~/Configured"))
        #expect(SharedSettings.load(folders: folders).notes == folders.location("~/Vault"))
    }

    @Test func mixedRecordingSurvivesDiarizationFailureAndProtectsEdits() async throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let media = SampleMedia()
        var log = ""
        let pipeline = TranscriptionPipeline(inputs: media, speech: media, storage: SampleStorage(root: space.root),
                                             peakMemoryMB: { 12 }, output: { log += $0 })
        var request = TranscriptionRequest(media: space.root.appendingPathComponent("Demo.mp4"))
        request.start = 2
        request.stop = 8
        try await pipeline.transcribe(request)
        let result = try JSONDecoder().decode(EngineResult.self, from: Data(contentsOf: space.root.appendingPathComponent("Demo/engine.json")))
        #expect(result.words.first?.text == "Hello")
        #expect(result.participants == ["Guest"])
        #expect(result.duration == 6)
        #expect(result.offset == 2)
        #expect(log.contains("12 MB"))
        let transcript = space.root.appendingPathComponent("Demo/transcript.md")
        try "edited".write(to: transcript, atomically: true, encoding: .utf8)
        await #expect(throws: CommandFailure.self) { try await pipeline.transcribe(request) }
        #expect(try String(contentsOf: transcript, encoding: .utf8) == "edited")
        request.force = true
        try await pipeline.transcribe(request)
        #expect(try String(contentsOf: transcript, encoding: .utf8).contains("Hello"))
    }

    @Test func packageWithOnlyAMicrophone() async throws {
        let space = TestWorkspace()
        defer { space.remove() }
        let package = try space.meeting()
        try Data([1]).write(to: package.micURL)
        let media = SampleMedia()
        let pipeline = TranscriptionPipeline(inputs: media, speech: media, storage: SampleStorage(root: space.root),
                                             peakMemoryMB: { 0 }, output: { _ in })
        try await pipeline.transcribe(TranscriptionRequest(media: package.folder))
        let lines = TranscriptLine.load(from: package)
        #expect(lines.first?.speaker == "Host")
        #expect(lines.first?.text.contains("Hello") == true)
    }
}
