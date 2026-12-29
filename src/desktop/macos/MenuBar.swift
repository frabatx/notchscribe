import AppKit
import EngineMac

// AppKit only. All controls, demo state and panel layout live in Avalonia.
private typealias Handler = @convention(c) (Int32) -> Void

@MainActor private final class MenuBar: NSObject {
    static let shared = MenuBar()
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    var send: Handler?
    var anchor: NSPoint?
    weak var panel: NSWindow?
    let clicks = OutsideClickMonitor()
    var openedAt: TimeInterval?

    func recording(_ active: Bool) {
        let symbol = active ? "record.circle.fill" : "display.2"
        let label = active ? "Recording · Click to stop or mark a moment" : "Notchscribe Desktop · Preview"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.button?.image = image
        item.button?.contentTintColor = active ? .systemRed : nil
        item.button?.toolTip = label
    }

    func start(_ handler: Handler) {
        send = handler
        guard let button = item.button else { return }
        recording(false)
        button.target = self
        button.action = #selector(click)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    @objc func click() {
        let event = NSApp.currentEvent
        openedAt = event?.type == .leftMouseUp ? event?.timestamp : nil
        anchor = event?.type == .leftMouseUp || event?.type == .rightMouseUp ? NSEvent.mouseLocation : nil
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            let menu = NSMenu()
            for (name, action) in [("Show preview", #selector(show)), ("Quit preview", #selector(quit))] {
                menu.addItem(withTitle: name, action: action, keyEquivalent: "").target = self
            }
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil
        } else {
            send?(0)
        }
    }

    @objc func show() { send?(1) }
    @objc func quit() { send?(2) }

    func attach(_ window: NSWindow) -> Int32 {
        panel = window
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.level = .statusBar
        window.hasShadow = true
        window.backgroundColor = .clear
        window.isOpaque = false
        guard let view = window.contentView else { return 0 }
        view.autoresizingMask = [.width, .height]
        view.wantsLayer = true
        view.layer?.cornerRadius = 14
        view.layer?.masksToBounds = true
        let box = view.bounds
        // Blur the desktop without adding a second, reflective rim around the panel.
        let glass = NSVisualEffectView(frame: box)
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 14
        glass.layer?.masksToBounds = true
        window.contentView = glass
        glass.addSubview(view)
        return 1
    }

    func watch(_ visible: Bool) {
        defer { openedAt = nil }
        guard visible, let panel else { clicks.stop(); return }
        clicks.start(panel: panel, button: item.button, openedAt: openedAt) { [weak self] in
            self?.send?(3)
        }
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    func metrics(_ output: UnsafeMutablePointer<Int32>) {
        // AppKit uses points with Y growing up. Return top-left coordinates in points.
        let icon = item.button?.window
        let hit = anchor.flatMap { p in NSScreen.screens.first { $0.frame.contains(p) } }
        let screen = hit ?? icon?.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let frame = screen.frame, work = screen.visibleFrame
        let top = min(work.maxY,frame.maxY - max(screen.safeAreaInsets.top, NSStatusBar.system.thickness))
        let iconX = icon.flatMap { w -> CGFloat? in
            guard w.isVisible, frame.intersects(w.frame), abs(frame.maxY - w.frame.maxY) < 6,
                  w.frame.width > 0, w.frame.midX > frame.midX else { return nil }
            return w.frame.midX
        }
        let x = (hit != nil ? anchor?.x : nil) ?? iconX ?? work.maxX - 40
        let origin = NSScreen.screens[0].frame.maxY
        for (i,v) in [work.minX, origin - top, work.width, top - work.minY, x, iconX == nil && hit == nil ? 0 : 1].enumerated() {
            output[i] = Int32(v.rounded())
        }
    }
}

@MainActor func setRecordingIndicator(_ active: Bool) {
    MenuBar.shared.recording(active)
}

@_cdecl("studio_start") @MainActor
public func start(_ handler: @convention(c) (Int32) -> Void) { MenuBar.shared.start(handler) }

@_cdecl("studio_attach") @MainActor
public func attach(_ ptr: UnsafeRawPointer) -> Int32 {
    let owner = Unmanaged<AnyObject>.fromOpaque(ptr).takeUnretainedValue()
    guard let window = (owner as? NSWindow) ?? (owner as? NSView)?.window else { return 0 }
    return MenuBar.shared.attach(window)
}

@_cdecl("studio_appearance") @MainActor
public func appearance(_ dark: Int32) {
    MenuBar.shared.panel?.contentView?.appearance = NSAppearance(named: dark == 1 ? .darkAqua : .aqua)
}

@_cdecl("studio_metrics") @MainActor
public func metrics(_ output: UnsafeMutablePointer<Int32>) { MenuBar.shared.metrics(output) }

@_cdecl("studio_watch") @MainActor
public func watch(_ visible: Int32) { MenuBar.shared.watch(visible != 0) }

@_cdecl("studio_stop") @MainActor
public func stop() {
    let bar = MenuBar.shared
    bar.watch(false)
    bar.send = nil
    NSStatusBar.system.removeStatusItem(bar.item)
}

// Exercise the real status button without synthesising input in other applications.
@_cdecl("studio_test_click") @MainActor
public func testClick() { MenuBar.shared.item.button?.performClick(nil) }

// Events stay inside the preview's own NSWindow. No global input or permissions.
@_cdecl("studio_test_input") @MainActor
public func testInput(_ x: Int32, _ y: Int32) {
    guard let w = MenuBar.shared.panel, w.isKeyWindow else { return }
    let time = ProcessInfo.processInfo.systemUptime
    if x < 0 {
        for kind in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: [], timestamp: time,
                windowNumber: w.windowNumber, context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
                isARepeat: false, keyCode: 53) { w.sendEvent(e) }
        }
        return
    }
    let point = NSPoint(x: CGFloat(x), y: w.frame.height - CGFloat(y))
    for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        if let e = NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [], timestamp: time,
            windowNumber: w.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1) { w.sendEvent(e) }
    }
}

@_cdecl("studio_test_frame") @MainActor
public func testFrame(_ output: UnsafeMutablePointer<Int32>) {
    let bar = MenuBar.shared
    guard let window = bar.panel else { return }
    let frame = window.frame, origin = NSScreen.screens[0].frame.maxY
    for (i,v) in [frame.minX, origin - frame.maxY, frame.width, frame.height].enumerated() {
        output[i] = Int32(v.rounded())
    }
    output[4] = window.isVisible ? 1 : 0
    output[5] = NSApp.activationPolicy() == .accessory ? 1 : 0
    output[6] = bar.item.button?.window?.isVisible == true ? 1 : 0
    output[7] = Int32(window.windowNumber)
}
