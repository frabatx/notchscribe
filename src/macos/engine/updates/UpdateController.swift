import ApplicationCore
import Combine
import Foundation

/// One controller for the menu, panel and settings. Only the live app delegate starts polling.
@MainActor
package final class UpdateController: ObservableObject {
    package enum State: Equatable {
        case idle, checking, checked, downloading, verified(URL), failed(UpdateError)
    }

    package let current: String
    @Published package private(set) var state: State = .idle
    @Published package private(set) var release: ReleaseUpdate?
    @Published package var automatic: Bool {
        didSet {
            guard automatic != oldValue else { return }
            defaults.set(automatic, forKey: Self.automaticKey)
            start()
        }
    }

    package var busy: Bool { state == .checking || state == .downloading }
    package var banner: ReleaseUpdate? {
        guard let release, state != .checking else { return nil }
        if case .verified = state { return nil }
        if defaults.string(forKey: Self.deferredTag) == release.tag,
           let until = defaults.object(forKey: Self.deferredUntil) as? Date, until > Date() { return nil }
        return release
    }

    private static let automaticKey = "automaticUpdateChecks"
    private static let deferredTag = "deferredUpdateTag"
    private static let deferredUntil = "deferredUpdateUntil"
    private static let day: TimeInterval = 24 * 60 * 60
    private let defaults: UserDefaults
    private let client: UpdateDownload
    private var schedule: Task<Void, Never>?

    package init(current: String, defaults: UserDefaults = .standard, client: UpdateDownload = UpdateDownload()) {
        self.current = current
        self.defaults = defaults
        self.client = client
        automatic = defaults.object(forKey: Self.automaticKey) as? Bool ?? true
    }

    deinit { schedule?.cancel() }

    package func start() {
        schedule?.cancel()
        guard automatic else { return }
        schedule = Task { [weak self] in
            while !Task.isCancelled {
                guard self != nil else { return }
                await self?.check()
                let delay: TimeInterval
                if case .failed = self?.state { delay = 3600 } else { delay = Self.day }
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
        }
    }

    package func remindLater() {
        guard let release else { return }
        objectWillChange.send()
        defaults.set(release.tag, forKey: Self.deferredTag)
        defaults.set(Date().addingTimeInterval(Self.day), forKey: Self.deferredUntil)
    }

    package func check() async {
        guard !busy, !Task.isCancelled else { return }
        let previous = state
        state = .checking
        do {
            let latest = try await client.check(current: current)
            try Task.checkCancellation()
            if case .verified(let file) = previous, let latest, latest == release,
               FileManager.default.fileExists(atPath: file.path) {
                state = previous
            } else {
                release = latest
                state = .checked
            }
        } catch {
            if Task.isCancelled {
                state = previous
            } else {
                release = nil
                state = .failed(error as? UpdateError ?? .unavailable)
            }
        }
    }

    package func download(to directory: URL) async {
        guard !busy, let release else { return }
        state = .downloading
        do {
            state = .verified(try await client.download(release, to: directory))
        } catch {
            state = .failed(error as? UpdateError ?? .unavailable)
        }
    }
}
