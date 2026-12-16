import EngineCore
import EngineMac
import Foundation
import Testing

@Suite struct VoiceStoreTests {
    @Test func concurrentUpdatesKeepEveryChange() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("voices.json")
        try await withThrowingTaskGroup(of: Void.self) { jobs in
            for index in 0..<24 {
                jobs.addTask {
                    try UnknownVoices.update(at: url) { $0.ignore(["demo|\(index)"]) }
                }
            }
            try await jobs.waitForAll()
        }
        let store = UnknownVoices.load(from: url)
        #expect(Set(store.ignored) == Set((0..<24).map { "demo|\($0)" }))
    }

    @Test func damagedFilesAreNeverOverwritten() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.appendingPathExtension("lock"))
        }
        let original = Data("{".utf8)
        try original.write(to: url)
        #expect(throws: DecodingError.self) {
            try VoiceLibrary.update(at: url) { $0.corrections["Demo"] = "Example" }
        }
        #expect(throws: DecodingError.self) {
            try UnknownVoices.update(at: url) { $0.ignore(["demo|1"]) }
        }
        #expect(try Data(contentsOf: url) == original)
    }

    @Test func anIgnoredPrintStaysDeletedDuringAnImport() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("unknown.json")
        let voice = UnknownVoice(recording: "demo", label: "S1", kind: .call, seconds: 42, date: "", vector: [1, 0])
        try UnknownVoices.update(at: url) { $0.ignore([voice.key]) }
        try UnknownVoices.update(at: url) { $0.replace(recording: voice.recording, with: [voice]) }
        let saved = try JSONDecoder().decode(UnknownVoices.self, from: Data(contentsOf: url))
        #expect(saved.voices.isEmpty)
        #expect(saved.ignored == [voice.key])
    }
}
