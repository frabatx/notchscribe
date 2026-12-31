import Darwin
import EngineCore
import Foundation

/// A marker can survive a crash. Only a live recorder holds the directory lock.
/// Access errors are treated as busy, never as permission to edit another app's session.
package final class DesktopRecordingLock {
    private let descriptor: Int32

    package init?(root: URL) {
        let fd = Darwin.open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            Darwin.close(fd)
            return nil
        }
        descriptor = fd
    }

    deinit { Darwin.close(descriptor) }

    package static func active(in root: URL) -> CurrentRecording? {
        let marker = root.appendingPathComponent(".current.json")
        guard let announced = CurrentRecording.load(from: marker) else { return nil }
        if DesktopRecordingLock(root: root) != nil { return nil }
        return announced
    }
}
