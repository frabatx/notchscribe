import Foundation

/// Free space on the disk holding `url`, in bytes: what is really free, not what macOS could purge.
public func freeDiskSpace(at url: URL) -> Int64? {
    (try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity.map(Int64.init)
}

/// Under this much free space macOS starts urgent clean-ups, and one of them stops the screen recordings.
public let lowDiskSpace: Int64 = 20_000_000_000

/// The warning for a nearly full disk; nil with enough space.
public func lowDiskWarning(freeBytes: Int64) -> String? {
    guard freeBytes < lowDiskSpace else { return nil }
    return "Disk almost full: \(freeBytes / 1_000_000_000) GB free. Below 20 GB macOS runs urgent clean-ups that can "
        + "stop the recording: notchscribe starts it again by itself, but it is better to free some space (old videos in Movies, for example)."
}
