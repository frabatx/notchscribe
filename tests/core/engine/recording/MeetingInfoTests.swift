import EngineCore
import Foundation
import Testing

@Suite struct MeetingInfoTests {
    private func info(preset: String, id: String? = nil, writeNote: Bool? = nil) -> MeetingInfo {
        var info = MeetingInfo(
            title: "Weekly sync", started: Date(timeIntervalSince1970: 0), recorder: "Sara Example", source: "display",
            preset: preset, headphones: true, obsidianFolder: nil)
        info.presetID = id
        info.writeNote = writeNote
        return info
    }

    private let withNote = PresetSummary(id: "A", name: "New preset", writeNote: true)
    private let transcriptOnly = PresetSummary(id: "B", name: "New preset", writeNote: false)

    @Test func twoPresetsWithTheSameNameAreToldApartByID() {
        let presets = [withNote, transcriptOnly]
        #expect(!info(preset: "New preset", id: "B", writeNote: false).writesNote(presets: presets))
        #expect(info(preset: "New preset", id: "A", writeNote: true).writesNote(presets: presets))
    }

    @Test func aRenamedOrDeletedPresetKeepsTheChoiceOfTheRecording() {
        var renamed = transcriptOnly
        renamed.name = "Trial"
        #expect(!info(preset: "New preset", id: "B", writeNote: false).writesNote(presets: [renamed]))
        // Deleted: the choice saved in the recording
        #expect(!info(preset: "Test", id: "gone", writeNote: false).writesNote(presets: [withNote]))
        #expect(info(preset: "Teams call", id: "gone", writeNote: true).writesNote(presets: [withNote]))
    }

    @Test func turnedOffSinceTheRecordingMeansNoNote() {
        var now = withNote
        now.writeNote = false
        #expect(!info(preset: "New preset", id: "A", writeNote: true).writesNote(presets: [now]))
    }

    @Test func olderRecordingsGoByNameAndEveryDoubtMeansNoNote() {
        // Only the name: one preset with it decides
        #expect(info(preset: "Teams call").writesNote(presets: [PresetSummary(id: "C", name: "Teams call", writeNote: true)]))
        // Two with that name that disagree: no note
        #expect(!info(preset: "New preset").writesNote(presets: [withNote, transcriptOnly]))
        // No preset with that name any more: no note
        #expect(!info(preset: "Gone").writesNote(presets: [withNote]))
        // The Italian name of a default preset, from the versions before 1.1
        let test = PresetSummary(id: "D", name: "Test (transcript only)", writeNote: false)
        let teams = PresetSummary(id: "E", name: "Teams call", writeNote: true)
        let former = ["Prova (solo trascrizione)": "Test (transcript only)", "Call Teams": "Teams call"]
        #expect(!info(preset: "Prova (solo trascrizione)").writesNote(presets: [teams, test], formerNames: former))
        #expect(info(preset: "Call Teams").writesNote(presets: [teams, test], formerNames: former))
    }

    @Test func theNewFieldsSurviveTheFileAndOldFilesStillRead() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("meeting-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let package = MeetingPackage(folder: folder)
        try package.writeInfo(info(preset: "New preset", id: "B", writeNote: false))
        let read = try package.readInfo()
        #expect(read.presetID == "B" && read.writeNote == false)
        // A meeting.json written before the two fields
        try Data("""
            {"title":"Old","started":"2026-11-02T09:00:00Z","recorder":"Sara Example","source":"teams",
             "preset":"Call Teams","headphones":true}
            """.utf8).write(to: package.infoURL)
        let old = try package.readInfo()
        #expect(old.presetID == nil && old.writeNote == nil)
    }
}
