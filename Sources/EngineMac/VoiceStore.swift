import ApplicationCore
import Darwin
import EngineCore
import Foundation

/// App and engine share these files. Lock a stable sibling because an atomic save
/// replaces the data file. Only a missing file can be initialized with an empty store.
private func updateStore<Store: Decodable & Equatable, Result>(
    at url: URL, empty: Store, save: (Store) throws -> Void, change: (inout Store) throws -> Result
) throws -> Result {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let fd = open(url.appendingPathExtension("lock").path, O_CREAT | O_RDWR | O_EXLOCK | O_CLOEXEC, 0o600)
    guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    defer { close(fd) }
    let previous: Store
    do {
        previous = try JSONDecoder().decode(Store.self, from: Data(contentsOf: url))
    } catch CocoaError.fileReadNoSuchFile {
        previous = empty
    }
    var store = previous
    let result = try change(&store)
    if store != previous { try save(store) }
    return result
}

extension VoiceLibrary {
    package static func update<T>(at url: URL = defaultURL, _ change: (inout VoiceLibrary) throws -> T) throws -> T {
        try updateStore(at: url, empty: VoiceLibrary(), save: { try $0.save(to: url) }, change: change)
    }
}

extension UnknownVoices {
    package static func update<T>(at url: URL = defaultURL, _ change: (inout UnknownVoices) throws -> T) throws -> T {
        try updateStore(at: url, empty: UnknownVoices(), save: { try $0.save(to: url) }) { store in
            // Clean up any prints kept by version 1.0, including on an otherwise empty update.
            store.remove(Set(store.ignored))
            return try change(&store)
        }
    }
}

package struct MacVoiceStorage: VoiceStorage {
    package let libraryURL: URL
    package let unknownURL: URL

    package init(libraryURL: URL = VoiceLibrary.defaultURL) {
        self.libraryURL = libraryURL
        unknownURL = UnknownVoices.location(beside: libraryURL)
    }

    package func updateLibrary<T>(_ change: (inout VoiceLibrary) throws -> T) throws -> T {
        try VoiceLibrary.update(at: libraryURL, change)
    }

    package func updateUnknown<T>(_ change: (inout UnknownVoices) throws -> T) throws -> T {
        try UnknownVoices.update(at: unknownURL, change)
    }
}
