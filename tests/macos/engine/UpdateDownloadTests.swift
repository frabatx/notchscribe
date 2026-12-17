import ApplicationCore
import CryptoKit
import EngineMac
import Foundation
import Testing

@Suite struct UpdateDownloadTests {
    private let file = "notchscribe-1.2.3-arm64.dmg"
    private let image = Data("a test disk image".utf8)

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func client(corrupt: String = "") throws -> UpdateDownload {
        let bytes = image
        let manifest = Data("\(digest(bytes))  \(file)\n".utf8)
        let assets: [[String: Any]] = [(file, bytes), ("SHA256SUMS", manifest)].map { name, data in
            ["name": name, "size": data.count, "digest": "sha256:\(digest(data))", "state": "uploaded"]
        }
        let feed = try JSONSerialization.data(withJSONObject: [
            "tag_name": "v1.2.3", "prerelease": false, "draft": false, "assets": assets,
        ])
        return UpdateDownload { url, limit in
            if url == ReleaseUpdate.latestURL { return feed }
            var data = url.lastPathComponent == "SHA256SUMS" ? manifest : bytes
            #expect(limit == data.count)
            if url.lastPathComponent == corrupt { data[0] ^= 1 }
            return data
        }
    }

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    @Test func rejectsTamperedManifestAndDMGWithoutWriting() async throws {
        let dir = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        for corrupt in ["SHA256SUMS", file] {
            let client = try client(corrupt: corrupt)
            let update = try #require(try await client.check(current: "1.2.2"))
            await #expect(throws: UpdateError.integrity) { try await client.download(update, to: dir) }
            #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
        }
    }

    @Test func verifiedFileIsQuarantinedAndNeverOverwrites() async throws {
        let dir = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let old = dir.appendingPathComponent(file)
        try Data("keep".utf8).write(to: old)
        let client = try client()
        let update = try #require(try await client.check(current: "1.2.2"))
        let saved = try await client.download(update, to: dir)
        #expect(try Data(contentsOf: old) == Data("keep".utf8))
        #expect(try Data(contentsOf: saved) == image)
        #expect(try saved.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil)
    }

    @Test func onlyGitHubCanReceiveRedirects() {
        #expect(UpdateDownload.allowsRedirect(URL(string: "https://release-assets.githubusercontent.com/download?token=test")))
        for url in ["http://github.com", "https://github.com.evil.example", "file:///tmp/file", "https://who@github.com",
                    "https://github.com:1234", "https://github.com@example.com"] {
            #expect(!UpdateDownload.allowsRedirect(URL(string: url)))
        }
    }

    @Test @MainActor func manualChecksAndDeferralSurviveDisabledPolling() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = UpdateController(current: "1.0.0", defaults: defaults, client: try client())
        #expect(controller.automatic)
        controller.automatic = false
        let next = UpdateController(current: "1.0.0", defaults: defaults, client: try client())
        next.start()
        await Task.yield()
        #expect(!next.automatic && next.state == .idle)
        await next.check()
        #expect(next.banner?.tag == "v1.2.3")
        next.remindLater()
        #expect(next.banner == nil)
        #expect(next.release != nil)
        let reopened = UpdateController(current: "1.0.0", defaults: defaults, client: try client())
        await reopened.check()
        #expect(reopened.banner == nil && reopened.release != nil)
        let fresh = UpdateController(current: "1.2.3", defaults: defaults, client: try client())
        await fresh.check()
        #expect(fresh.release == nil && fresh.state == .checked)
    }

    @Test @MainActor func automaticCheckReportsFailureOnlyInSettings() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = UpdateController(current: "1.0.0", defaults: defaults, client: UpdateDownload { url, _ in
            #expect(url == ReleaseUpdate.latestURL)
            throw URLError(.notConnectedToInternet)
        })
        controller.start()
        defer { controller.automatic = false }
        for _ in 0..<100 {
            if controller.state == .failed(.unavailable) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(controller.state == .failed(.unavailable))
        #expect(controller.banner == nil && controller.release == nil)
    }

    /// Explicit opt-in for release testing. No network request in the normal test suite.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NOTCHSCRIBE_TEST_LIVE_RELEASE"] == "1"))
    func publicGitHubDownload() async throws {
        let dir = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let service = UpdateDownload()
        let update = try #require(try await service.check(current: "0.0.0"))
        let saved = try await service.download(update, to: dir)
        #expect(try saved.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil)
        #expect(try digest(Data(contentsOf: saved)) == update.digest)
        print("Verified public download \(update.tag), \(update.size) bytes.")
    }
}
