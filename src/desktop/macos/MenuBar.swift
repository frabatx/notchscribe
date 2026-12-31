import AppKit
import EngineMac

// AppKit only. All controls, demo state and panel layout live in Avalonia.
private typealias Handler = @convention(c) (Int32) -> Void

@MainActor private final class MenuBar: NSObject {
    static let shared = MenuBar()
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var send: Handler?
    var anchor: NSPoint?
    weak var panel: NSWindow?
    let clicks = OutsideClickMonitor()
    var openedAt: TimeInterval?

    // Keep in sync with Indicator in DesktopStatus.cs.
    enum Icon: Int32 { case idle, working, draft, notice, recording, muted }
    var icon: Icon = .idle
    var unread = 0
    var live: Bool { icon == .recording || icon == .muted }
    var micAction: String { icon == .muted ? "Unmute microphone" : "Mute microphone" }

    func update(_ next: Icon, time: String, unread: Int) {
        guard let button = item.button else { return }
        let changed = next != icon || button.image == nil
        icon = next
        self.unread = unread
        let (symbol, tint, label): (String, NSColor?, String) = switch icon {
        case .idle: ("waveform.circle", nil, "Notchscribe Desktop")
        case .working: ("hourglass", nil, "Processing…")
        case .draft: ("doc.text.fill", .systemOrange, "Draft ready for review")
        case .notice: ("bell.badge", nil, "Notifications")
        case .recording: ("mic.fill", .systemRed, "Recording")
        case .muted: ("mic.slash.fill", .systemOrange, "Microphone muted")
        }
        if changed {
            var image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            if let tint {
                image = image?.withSymbolConfiguration(.init(paletteColors: [tint]))
                image?.isTemplate = false
            }
            button.image = image
        }
        // The menu bar may be light over one display and dark over the other.
        // Let AppKit paint the plain title independently of the microphone.
        let badge = unread > 0 ? " •" : ""
        button.title = live ? " " + time + badge : (icon == .idle || icon == .notice ? "" : badge)
        let detail = unread > 0 ? " · \(unread) unread" : ""
        button.toolTip = (live ? "\(micAction) in this recording · Click the time to open" : label) + detail
        button.setAccessibilityLabel("notchscribe · " + label + (live ? " " + time : "") + detail)
    }

    func start(_ handler: Handler) {
        send = handler
        guard let button = item.button else { return }
        button.imagePosition = .imageLeading
        button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        update(.idle, time: "", unread: 0)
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
            if live { menu.addItem(withTitle: micAction, action: #selector(mute), keyEquivalent: "").target = self }
            let notifications = unread == 0 ? "Notifications" : "Notifications (\(unread))"
            for (name, action) in [("Show Notchscribe", #selector(show)), (notifications, #selector(notices)), ("Task board", #selector(board)), ("Settings…", #selector(settings)), ("Quit Notchscribe", #selector(quit))] {
                menu.addItem(withTitle: name, action: action, keyEquivalent: "").target = self
            }
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil
        } else if live, let button = item.button, let event,
                  event.type == .leftMouseUp, event.window === button.window {
            activate(at: button.convert(event.locationInWindow, from: nil), in: button)
        } else { send?(0) }
    }

    func activate(at point: NSPoint, in button: NSStatusBarButton) {
        let image = button.cell?.imageRect(forBounds: button.bounds) ?? .zero
        if live && !image.isEmpty && point.x <= image.maxX + 1 {
            mute()
        } else {
            send?(0)
        }
    }

    @objc func show() { send?(1) }
    @objc func mute() { send?(4) }
    @objc func notices() { send?(5) }
    @objc func settings() { send?(6) }
    @objc func board() { send?(7) }
    @objc func quit() { send?(2) }

    func attach(_ window: NSWindow) -> Int32 {
        panel = window
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.level = .statusBar
        // The system shadow includes a one-point bright rim. Draw a half-point
        // edge on the blur layer so the outline stays inside the panel.
        window.hasShadow = false
        window.backgroundColor = .clear
        window.isOpaque = false
        guard let view = window.contentView else { return 0 }
        view.autoresizingMask = [.width, .height]
        view.wantsLayer = true
        let box = view.bounds
        let glass = NSVisualEffectView(frame: box)
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 10
        glass.layer?.borderWidth = 0.5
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

@_cdecl("studio_status") @MainActor
public func status(_ icon: Int32, _ time: UnsafePointer<CChar>, _ unread: Int32) {
    MenuBar.shared.update(MenuBar.Icon(rawValue: icon) ?? .idle, time: String(cString: time), unread: Int(unread))
}

@_cdecl("studio_start") @MainActor
public func start(_ handler: @convention(c) (Int32) -> Void) { MenuBar.shared.start(handler) }

@_cdecl("studio_attach") @MainActor
public func attach(_ ptr: UnsafeRawPointer) -> Int32 {
    let owner = Unmanaged<AnyObject>.fromOpaque(ptr).takeUnretainedValue()
    guard let window = (owner as? NSWindow) ?? (owner as? NSView)?.window else { return 0 }
    return MenuBar.shared.attach(window)
}

// Only the translucent rail reveals the native material. The editor paints its own opaque surface.
@_cdecl("studio_sidebar") @MainActor
public func sidebar(_ ptr: UnsafeRawPointer, _ dark: Int32) -> Int32 {
    let owner = Unmanaged<AnyObject>.fromOpaque(ptr).takeUnretainedValue()
    guard let window = (owner as? NSWindow) ?? (owner as? NSView)?.window,
          let view = window.contentView else { return 0 }
    let glass: NSVisualEffectView
    if let current = view as? NSVisualEffectView {
        glass = current
    } else {
        window.isOpaque = false
        window.backgroundColor = .clear
        glass = NSVisualEffectView(frame: view.bounds)
        glass.material = .sidebar
        glass.blendingMode = .behindWindow
        glass.state = .active
        view.autoresizingMask = [.width, .height]
        window.contentView = glass
        glass.addSubview(view)
        view.frame = glass.bounds
    }
    glass.appearance = NSAppearance(named: dark == 1 ? .darkAqua : .aqua)
    return 1
}

@_cdecl("studio_appearance") @MainActor
public func appearance(_ dark: Int32) {
    guard let view = MenuBar.shared.panel?.contentView else { return }
    view.appearance = NSAppearance(named: dark == 1 ? .darkAqua : .aqua)
    view.layer?.borderColor = (dark == 1 ? NSColor.white : .black).withAlphaComponent(0.16).cgColor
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

@_cdecl("studio_test_status") @MainActor
public func testStatus(_ micClick: Int32) -> Int32 {
    let bar = MenuBar.shared
    guard let button = bar.item.button, button.image != nil, button.contentTintColor == nil else { return -1 }
    if bar.live {
        guard button.title.contains(":"), let image = button.cell?.imageRect(forBounds: button.bounds),
              image.width > 0, image.maxX < button.bounds.maxX - 20 else { return -2 }
        if micClick != 0 {
            bar.activate(at: NSPoint(x: micClick == 1 ? image.midX : button.bounds.maxX - 8, y: button.bounds.midY), in: button)
        }
    }
    return bar.icon.rawValue
}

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

// Exercise only the test window's local event handling, without posting any system input.
@_cdecl("studio_reduce_motion") @MainActor
public func reduceMotion() -> Int32 {
    NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 0
}

@_cdecl("studio_test_drag") @MainActor
public func testDrag(_ ptr: UnsafeRawPointer, _ x: Double, _ y: Double, _ endX: Double, _ endY: Double) {
    let owner = Unmanaged<AnyObject>.fromOpaque(ptr).takeUnretainedValue()
    guard let window = (owner as? NSWindow) ?? (owner as? NSView)?.window,
          let view = window.contentView, window.isVisible else { return }
    let time = ProcessInfo.processInfo.systemUptime
    func mouse(_ type: NSEvent.EventType, _ x: Double, _ y: Double) {
        let point = view.convert(NSPoint(x: x, y: view.isFlipped ? y : view.bounds.height - y), to: nil)
        if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: time,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1) {
            window.sendEvent(event)
        }
    }
    mouse(.leftMouseDown, x, y)
    mouse(.leftMouseDragged, (x + endX) / 2, (y + endY) / 2)
    mouse(.leftMouseDragged, endX, endY)
    mouse(.leftMouseUp, endX, endY)
}
