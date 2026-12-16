import ApplicationCore
import CoreGraphics
import EngineCore
import EngineMac
import Foundation

/// One set of adapters per app instance. Constructing it never reads a secret
/// or requests permissions. Tests can supply their own services.
struct AppServices {
    var trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    var processing = Processing(tools: MacTools(), log: AppLog.write)
    let permissions: any PermissionService
    let makePlayback: @MainActor () -> any AudioPlayback
    let devices: any CaptureDevices
    let capture: any CaptureService<CGImage>
    let notifications: any NotificationService
    let anthropic: any SecretStore
    let notion: any SecretStore

    var notionClient: NotionClient? { notion.read().map(NotionClient.init(token:)) }

    @MainActor static let live = AppServices(
        permissions: MacPermissions(),
        makePlayback: { MacAudioPlayback() },
        devices: MacDevices(),
        capture: MacCapture(),
        notifications: MacNotifications(),
        anthropic: KeychainSecret(
            service: "it.frabatx.notchscribe.anthropic", account: "api-key", label: "notchscribe — Anthropic API key"),
        notion: KeychainSecret(
            service: "it.frabatx.notchscribe.notion", account: "integration", label: "notchscribe — Notion integration"))
}
