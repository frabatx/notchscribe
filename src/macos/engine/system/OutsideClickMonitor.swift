import AppKit

/// AppKit sends a mouse down to either the local monitor or the global one.
/// Both are needed for a non-activating panel, even when it never held focus.
@MainActor
package final class OutsideClickMonitor {
    package init() {}
    private var monitors: [Any] = []

    package func start(panel: NSWindow, button: NSStatusBarButton?, openedAt: TimeInterval?, dismiss: @escaping () -> Void) {
        stop()
        let buttons: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let outside: (NSEvent) -> Void = { [weak panel] event in
            guard let panel, panel.attachedSheet == nil, NSApp.modalWindow == nil else { return }
            // A delayed mouse down belonging to the opening mouse up must not undo the toggle.
            if let openedAt, event.timestamp <= openedAt { return }
            dismiss()
        }
        let global = NSEvent.addGlobalMonitorForEvents(matching: buttons, handler: outside)
        let local = NSEvent.addLocalMonitorForEvents(matching: buttons) { [weak panel, weak button] event in
            guard let target = event.window, target !== button?.window, target.level < .popUpMenu,
                  !(target is NSSavePanel) else { return event }
            var owner: NSWindow? = target
            while let window = owner {
                if window === panel { return event }
                owner = window.parent ?? window.sheetParent
            }
            outside(event)
            return event
        }
        monitors = [global, local].compactMap { $0 }
    }

    package func stop() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
    }
}
