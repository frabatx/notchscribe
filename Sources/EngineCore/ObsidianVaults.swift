import Foundation

/// The vaults Obsidian knows on this Mac, from its own list (obsidian.json): the guide offers them for the notes,
/// the one opened last first. Only those still on disk.
public struct ObsidianVault: Equatable, Sendable {
    public var path: String
    public var name: String { (path as NSString).lastPathComponent }
    /// Open in Obsidian now
    public var open: Bool

    public static var listURL: URL {
        UserFolders.current.obsidianList
    }

    public static func all(from file: URL = listURL) -> [ObsidianVault] {
        guard let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let vaults = json["vaults"] as? [String: [String: Any]]
        else { return [] }
        return vaults.values
            .compactMap { vault -> (ObsidianVault, Double)? in
                guard let path = vault["path"] as? String, FileManager.default.fileExists(atPath: path) else { return nil }
                return (ObsidianVault(path: path, open: vault["open"] as? Bool ?? false), vault["ts"] as? Double ?? 0)
            }
            .sorted { $0.0.open != $1.0.open ? $0.0.open : $0.1 > $1.1 }
            .map(\.0)
    }
}

/// Where the notes go on a new installation: the vault Obsidian opened last, otherwise ~/Documents/Note.
public func defaultNotesFolder() -> URL {
    UserFolders.current.notes
}
