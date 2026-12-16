import EngineCore
import Foundation
import Testing

@Suite struct ObsidianVaultsTests {
    @Test func theOpenVaultFirstThenTheLatestAndOnlyThoseOnDisk() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vaults-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["Lavoro", "Vecchio", "Nuovo"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let list: [String: Any] = ["vaults": [
            "a": ["path": root.appendingPathComponent("Vecchio").path, "ts": 100],
            "b": ["path": root.appendingPathComponent("Nuovo").path, "ts": 300],
            "c": ["path": root.appendingPathComponent("Lavoro").path, "ts": 200, "open": true],
            "d": ["path": root.appendingPathComponent("Cancellato").path, "ts": 400],
        ]]
        let file = root.appendingPathComponent("obsidian.json")
        try JSONSerialization.data(withJSONObject: list).write(to: file)
        #expect(ObsidianVault.all(from: file).map(\.name) == ["Lavoro", "Nuovo", "Vecchio"])
        #expect(ObsidianVault.all(from: root.appendingPathComponent("manca.json")).isEmpty)
    }
}
