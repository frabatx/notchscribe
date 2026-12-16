import Foundation

/// An individual credential. Checking its presence must not read its value.
package protocol SecretStore: Sendable {
    var exists: Bool { get }
    func read() -> String?
    func save(_ value: String) throws
    func remove() throws
}

@MainActor
package protocol NotificationService: Sendable {
    func setUp(onOpen: @escaping (URL) -> Void)
    func post(title: String, body: String, folder: URL)
}

package enum PermissionState: Sendable {
    case notDetermined, authorized, denied
}

@MainActor
package protocol PermissionService {
    var microphone: PermissionState { get }
    var screen: Bool { get }
    func notifications() async -> PermissionState
    func requestMicrophone() async
    func requestScreen()
    func requestNotifications() async
}

@MainActor
package protocol AudioPlayback: AnyObject {
    func play(_ url: URL, from seconds: Double) throws -> Bool
    func stop()
}
