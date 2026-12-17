import ApplicationCore
import Foundation
import Testing

@Suite struct ReleaseUpdateTests {
    private let sha = String(repeating: "a", count: 64)
    private let filename = "notchscribe-1.10.0-arm64.dmg"

    private func feed(tag: String = "v1.10.0", flag: String? = nil, names: [String]? = nil,
                      hash: String? = nil, size: Int = 100) throws -> Data {
        let assets: [[String: Any]] = (names ?? [filename, "SHA256SUMS"]).map { name in
            ["name": name, "size": size, "digest": "sha256:\(hash ?? sha)", "state": "uploaded",
             "browser_download_url": "https://example.invalid/untrusted"]
        }
        return try JSONSerialization.data(withJSONObject: [
            "tag_name": tag, "draft": flag == "draft", "prerelease": flag == "prerelease", "assets": assets,
        ])
    }

    private func parse(_ data: Data, current: String = "1.9.9") throws -> ReleaseUpdate? {
        try ReleaseUpdate.available(in: data, current: current, assetSuffix: "arm64.dmg")
    }

    @Test func numericComparisonAndTrustedLinks() throws {
        let release = try #require(try parse(feed()))
        #expect(release.notesURL.absoluteString == "https://github.com/frabatx/notchscribe/releases/tag/v1.10.0")
        #expect(release.downloadURL.absoluteString == "https://github.com/frabatx/notchscribe/releases/download/v1.10.0/\(filename)")
        #expect(release.checksumsURL.lastPathComponent == "SHA256SUMS")
        #expect(try parse(feed(), current: "1.10.0") == nil)
        #expect(try parse(feed(), current: "2.0.0") == nil)
        #expect(try parse(feed(flag: "draft")) == nil)
        #expect(try parse(feed(flag: "prerelease")) == nil)
    }

    @Test func malformedTagsAndMetadataFailClosed() throws {
        for tag in ["v2.0", "v2.00.1", "v2.0.0-beta", "v2.0.1/../file", "2.0.1", "v-2.0.0", "v2.0.1+build"] {
            #expect(throws: UpdateError.invalidRelease) { try parse(feed(tag: tag)) }
        }
        for data in try [feed(hash: "zz"), feed(size: -1), feed(size: 1_000_000_000),
                         feed(names: [filename]), feed(names: ["SHA256SUMS", "other.dmg"]),
                         feed(names: ["SHA256SUMS", filename, filename]), Data()] {
            #expect(throws: UpdateError.invalidRelease) { try parse(data) }
        }
    }

    @Test func manifestMustIdentifyOneExactFile() throws {
        let entry = "\(sha)  \(filename)\n"
        for text in [entry, entry + entry, entry.replacingOccurrences(of: filename, with: "./" + filename),
                     entry.replacingOccurrences(of: sha, with: String(repeating: "f", count: 64))] {
            let release = try #require(try parse(feed(size: text.utf8.count)))
            let bytes = Data(text.utf8)
            if text == entry { try release.verifyChecksums(bytes, sha256: sha) }
            else { #expect(throws: UpdateError.integrity) { try release.verifyChecksums(bytes, sha256: sha) } }
            #expect(throws: UpdateError.integrity) { try release.verifyChecksums(bytes, sha256: "wrong") }
        }
    }
}
