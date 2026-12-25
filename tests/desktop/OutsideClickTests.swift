import AppKit

// Send events only to this test process. No Accessibility permission or global input.
@main
struct OutsideClickTests {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        func window() -> NSWindow {
            NSWindow(contentRect: NSRect(x: 10, y: 10, width: 40, height: 40),
                     styleMask: .borderless, backing: .buffered, defer: false)
        }
        let panel = window(), child = window(), menu = window(), other = window()
        panel.addChildWindow(child, ordered: .above)
        menu.level = .popUpMenu
        let monitor = OutsideClickMonitor()
        var clicks = 0
        func send(_ target: NSWindow, _ type: NSEvent.EventType = .leftMouseDown, time: TimeInterval = 10) {
            let event = NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: time,
                windowNumber: target.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            app.sendEvent(event)
        }

        monitor.start(panel: panel, button: nil, openedAt: 9) { clicks += 1 }
        send(panel)
        send(child)
        send(menu)
        send(other, time: 9)
        precondition(clicks == 0, "Opening, panel, child and menu clicks must not dismiss")
        send(other)
        precondition(clicks == 1, "The first outside click must dismiss")
        monitor.start(panel: panel, button: nil, openedAt: nil) { clicks += 1 }
        send(other, .rightMouseDown)
        precondition(clicks == 2, "Automatic opening must dismiss immediately, without duplicate monitors")
        send(other, .otherMouseDown)
        precondition(clicks == 3)
        monitor.stop()
        send(other)
        precondition(clicks == 3, "Hidden panels must not observe clicks")
        print("Passed outside click tests")
    }
}
