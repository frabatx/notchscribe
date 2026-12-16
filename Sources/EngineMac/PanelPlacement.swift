import Foundation

/// All coordinates are AppKit screen coordinates. A status item can be mirrored
/// on multiple menu bars even though its window reports just one screen.
package enum PanelPlacement {
    package static func frame(
        size: CGSize, screen: CGRect, visible: CGRect, menuHeight: CGFloat,
        icon: CGRect?, click: CGPoint?
    ) -> CGRect {
        let inset: CGFloat = 8
        let usableIcon = icon.flatMap { screen.intersects($0) ? $0 : nil }
        let center = click?.x ?? usableIcon?.midX
        let right = visible.maxX - size.width - inset
        let x = max(visible.minX + inset, min(right, center.map { $0 - size.width / 2 } ?? right))
        // In full screen, the temporary menu bar is part of the visible frame.
        let menuBottom = usableIcon?.minY ?? (screen.maxY - menuHeight)
        let top = min(visible.maxY, menuBottom) - 4
        let y = min(max(visible.minY + inset, top - size.height), visible.maxY - size.height - 4)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}
