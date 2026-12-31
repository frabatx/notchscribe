import EngineCore
import EngineMac
import Foundation
import Testing

@Suite struct DesktopRecordingLockTests {
    @Test func staleMarkerDoesNotHideTheLastCall() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let marker = root.appendingPathComponent(".current.json")
        let call = CurrentRecording(folder: root.appendingPathComponent("call").path,
                                    started: Date(timeIntervalSince1970: 123456))
        func record() throws {
            let lock = try #require(DesktopRecordingLock(root: root))
            try withExtendedLifetime(lock) {
                #expect(DesktopRecordingLock.active(in: root) == nil)
                try call.save(to: marker)
                #expect(DesktopRecordingLock.active(in: root) == call)
                #expect(DesktopRecordingLock(root: root) == nil)
            }
        }
        // Release the lock without clearing the marker, as on abnormal exit.
        try record()
        #expect(DesktopRecordingLock.active(in: root) == nil)
        #expect(CurrentRecording.load(from: marker) == call)
        #expect(DesktopRecordingLock(root: root) != nil)
    }
}
