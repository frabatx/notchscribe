import EngineCore
import EngineMac
import Foundation
import Testing

@Suite struct KeychainTests {
    /// A real item in the login keychain, under a name of its own, deleted at the end
    @Test func savedReplacedAndRemoved() throws {
        let secret = KeychainSecret(
            service: "it.frabatx.notchscribe.prova-\(UUID().uuidString)", account: "prova", label: "notchscribe — prova dei test")
        defer { try? secret.remove() }
        #expect(secret.read() == nil)
        #expect(!secret.exists)
        try secret.save("sk-ant-prima")
        #expect(secret.exists)
        #expect(secret.read() == "sk-ant-prima")
        try secret.save("sk-ant-seconda")  // the second one replaces it, no duplicate
        #expect(secret.read() == "sk-ant-seconda")
        try secret.remove()
        #expect(secret.read() == nil)
        try secret.remove()  // already gone: nothing to do
    }
}
