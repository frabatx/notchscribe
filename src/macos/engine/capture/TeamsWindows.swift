import CoreGraphics
import Foundation

/// The titles of the Teams windows open now (the macOS screen recording permission shows them).
public func teamsWindowTitles() -> [String] {
    guard let windows = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else { return [] }
    return windows.compactMap { window in
        guard let owner = window[kCGWindowOwnerName as String] as? String, owner.hasPrefix("Microsoft Teams"),
              let title = window[kCGWindowName as String] as? String, !title.isEmpty
        else { return nil }
        return title
    }
}

/// Where Teams puts the button to leave the call, in the window's points from its top left corner: the top band of
/// the toolbar, on the right.
public func leaveButtonArea(windowSize size: CGSize) -> CGRect {
    CGRect(x: size.width * 0.55, y: 0, width: size.width * 0.45, height: min(120, size.height))
}
