import AVFoundation
import CoreGraphics
import EngineCore
import UserNotifications

@MainActor
package struct MacPermissions: PermissionService {
    package init() {}

    package var microphone: PermissionState {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined: .notDetermined
        case .authorized: .authorized
        default: .denied
        }
    }

    package var screen: Bool { CGPreflightScreenCaptureAccess() }

    package func notifications() async -> PermissionState {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: .notDetermined
        case .authorized, .provisional: .authorized
        default: .denied
        }
    }

    package func requestMicrophone() async {
        _ = await AVCaptureDevice.requestAccess(for: .audio)
    }

    package func requestScreen() {
        _ = CGRequestScreenCaptureAccess()
    }

    package func requestNotifications() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }
}
