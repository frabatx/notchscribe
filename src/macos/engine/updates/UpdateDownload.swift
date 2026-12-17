import ApplicationCore
import CoreServices
import CryptoKit
import Foundation

/// This session has no credentials, cookies or disk cache. Release attachments redirect to GitHub's CDN.
private final class GitHubRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(UpdateDownload.allowsRedirect(request.url) ? request : nil)
    }
}

package struct UpdateDownload: Sendable {
    package typealias Fetch = @Sendable (URL, Int) async throws -> Data
    private let fetch: Fetch

    package init(fetch: @escaping Fetch = { try await UpdateDownload.load($0, limit: $1) }) {
        self.fetch = fetch
    }

    package func check(current: String) async throws -> ReleaseUpdate? {
        let data = try await fetch(ReleaseUpdate.latestURL, 1024 * 1024)
        return try ReleaseUpdate.available(in: data, current: current, assetSuffix: "arm64.dmg")
    }

    package func download(_ update: ReleaseUpdate, to directory: URL) async throws -> URL {
        let sums = try await fetch(update.checksumsURL, update.checksumsSize)
        try update.verifyChecksums(sums, sha256: Self.digest(sums))
        try Task.checkCancellation()
        let bytes = try await fetch(update.downloadURL, update.size)
        guard bytes.count == update.size, Self.digest(bytes) == update.digest else { throw UpdateError.integrity }
        try Task.checkCancellation()
        do {
            // Keep the DMG private until both verification and the system quarantine marker succeed.
            let files = FileManager.default
            let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                        appropriateFor: directory, create: true)
            defer { try? files.removeItem(at: staging) }
            let file = staging.appendingPathComponent(update.filename)
            try bytes.write(to: file, options: .withoutOverwriting)
            try (file as NSURL).setResourceValue([
                kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload,
                kLSQuarantineOriginURLKey as String: update.notesURL as CFURL,
                kLSQuarantineDataURLKey as String: update.downloadURL as CFURL,
            ] as NSDictionary, forKey: .quarantinePropertiesKey)
            try Task.checkCancellation()
            var destination = directory.appendingPathComponent(update.filename)
            if files.fileExists(atPath: destination.path) {
                let name = file.deletingPathExtension().lastPathComponent
                destination = directory.appendingPathComponent("\(name)-\(UUID().uuidString.prefix(8)).dmg")
            }
            try files.moveItem(at: file, to: destination)
            return destination
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw UpdateError.couldNotSave
        }
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    package static func allowsRedirect(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host else { return false }
        return ["github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(host)
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 180
        config.httpAdditionalHeaders = ["User-Agent": "notchscribe-update-checker"]
        return URLSession(configuration: config, delegate: GitHubRedirects(), delegateQueue: nil)
    }()

    package static func load(_ url: URL, limit: Int) async throws -> Data {
        let (bytes, response) = try await session.bytes(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.unavailable }
        guard response.expectedContentLength <= limit else { throw UpdateError.integrity }
        var result = Data()
        for try await byte in bytes {
            guard result.count < limit else { throw UpdateError.integrity }
            result.append(byte)
        }
        return result
    }
}
