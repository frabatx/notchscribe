import EngineCore
import Foundation
import Testing

@Suite struct NotePointsTests {
    @Test func retryingAnotherRecordingNeverChangesItsPoints() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("first")
        let b = root.appendingPathComponent("second")
        for folder in [a, b] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        var first = NotePoints(folder: a)
        first.text = "  First meeting  "
        try first.save(for: a)
        var second = NotePoints(folder: b)
        second.text = "Second meeting"
        try second.save(for: a)
        #expect(NotePoints(loading: a).text == "First meeting")
        #expect(NotePoints(loading: b).text.isEmpty)
    }

    @Test func clearingPointsOnlyRemovesThePanelText() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let assistant = MeetingPackage(folder: folder).assistantPointsURL
        try "Context".write(to: assistant, atomically: true, encoding: .utf8)
        var points = NotePoints(folder: folder)
        points.text = "Example"
        try points.save(for: folder)
        points.text = "  "
        try points.save(for: folder)
        try points.save(for: folder)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("punti.md").path))
        #expect(try String(contentsOf: assistant, encoding: .utf8) == "Context")
    }
}
