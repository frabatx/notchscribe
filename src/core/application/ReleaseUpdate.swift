import Foundation

/// Only stable vMAJOR.MINOR.PATCH releases belong on the update channel.
private struct ReleaseVersion: Comparable {
    let parts: [Int]

    init(_ text: String) throws {
        let fields = text.split(separator: ".", omittingEmptySubsequences: false)
        let values = fields.compactMap { Int($0) }
        guard fields.count == 3, values.count == 3, values.allSatisfy({ $0 >= 0 }),
              values.map(String.init).joined(separator: ".") == text else { throw UpdateError.invalidRelease }
        parts = values
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.parts.lexicographicallyPrecedes(rhs.parts) }
}

package enum UpdateError: Error, Equatable {
    case invalidRelease, unavailable, integrity, couldNotSave
}

/// All links are derived from this public repository and a validated tag, never release notes or arbitrary URLs.
package struct ReleaseUpdate: Equatable, Sendable {
    private static let repository = "frabatx/notchscribe"
    package static let latestURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    private static let releases = URL(string: "https://github.com/\(repository)/releases")!

    package let tag: String
    package let filename: String
    package let size: Int
    package let digest: String
    package let checksumsDigest: String
    package let checksumsSize: Int
    package var notesURL: URL { Self.releases.appendingPathComponent("tag/\(tag)") }
    private var assetsURL: URL { Self.releases.appendingPathComponent("download/\(tag)") }
    package var downloadURL: URL { assetsURL.appendingPathComponent(filename) }
    package var checksumsURL: URL { assetsURL.appendingPathComponent("SHA256SUMS") }

    private struct Release: Decodable {
        let tag_name: String
        let draft, prerelease: Bool
        let assets: [Asset]
    }

    private struct Asset: Decodable {
        let name, state: String
        let digest: String?
        let size: Int
    }

    package static func available(in data: Data, current: String, assetSuffix: String) throws -> Self? {
        guard let release = try? JSONDecoder().decode(Release.self, from: data) else { throw UpdateError.invalidRelease }
        guard !release.draft, !release.prerelease else { return nil }
        guard release.tag_name.hasPrefix("v") else { throw UpdateError.invalidRelease }
        let version = String(release.tag_name.dropFirst())
        guard try ReleaseVersion(current) < ReleaseVersion(version) else { return nil }

        func asset(_ name: String, limit: Int) throws -> (size: Int, hash: String) {
            let matches = release.assets.filter { $0.name == name }
            guard matches.count == 1, let file = matches.first, file.state == "uploaded",
                  (1...limit).contains(file.size), let digest = file.digest, digest.hasPrefix("sha256:"),
                  digest.count == 71, digest.dropFirst(7).allSatisfy({ $0.isASCII && $0.isHexDigit })
            else { throw UpdateError.invalidRelease }
            return (file.size, String(digest.dropFirst(7)).lowercased())
        }
        let name = "notchscribe-\(version)-\(assetSuffix)"
        let file = try asset(name, limit: 128 * 1024 * 1024)
        let sums = try asset("SHA256SUMS", limit: 64 * 1024)
        return Self(tag: release.tag_name, filename: name, size: file.size, digest: file.hash,
                    checksumsDigest: sums.hash, checksumsSize: sums.size)
    }

    /// Reject ambiguous names, duplicate entries and a manifest for another build.
    package func verifyChecksums(_ data: Data, sha256: String) throws {
        guard data.count == checksumsSize, sha256 == checksumsDigest,
              let text = String(data: data, encoding: .utf8) else { throw UpdateError.integrity }
        let hashes = text.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            let fields = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard fields.count == 2, fields[1].drop(while: \.isWhitespace) == filename else { return nil }
            return fields[0].lowercased()
        }
        guard hashes == [digest] else { throw UpdateError.integrity }
    }
}
