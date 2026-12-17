import AppKit
import Combine
import EngineMac
import SwiftUI

/// The panel under the menu bar icon. It opens with a click on the icon or ⌃⌥N, and by itself when something
/// deserves attention: a call starting or ending, a note to approve, a problem.
@MainActor
final class PanelController {
    private let model: AppModel
    private let window: NSPanel
    private let host: NSHostingView<PanelRootView>
    /// Asks SwiftUI how much room the current content needs
    private let measurer: NSHostingController<PanelRootView>
    private weak var icon: NSStatusBarButton?
    private var clickMonitor: Any?
    private var anchor: CGPoint?
    private var openedAt: TimeInterval?
    private var presentation = 0
    /// Opened by itself: a click elsewhere does not close it for a while, so it is not missed
    private var pinnedUntil: Date?
    private var subscriptions = Set<AnyCancellable>()

    var isOpen: Bool { window.isVisible }

    init(model: AppModel, icon: NSStatusBarButton?, onMenu: @escaping () -> Void) {
        self.model = model
        self.icon = icon
        host = NSHostingView(rootView: PanelRootView(model: model, onMenu: onMenu))
        measurer = NSHostingController(rootView: PanelRootView(model: model, onMenu: onMenu))
        // The panel sets its own frame from the measured content; otherwise the hosting view's
        // constraints can pin the window to an outdated (even zero) size
        host.sizingOptions = []
        window = KeyPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        // The system's glass, as the menu bar panels of other apps (the Borsellino's) get it from macOS
        let glass = NSGlassEffectView()
        glass.cornerRadius = 14
        host.autoresizingMask = [.width, .height]
        glass.contentView = host
        window.contentView = glass

        model.$phase.receive(on: RunLoop.main).sink { [weak self] phase in
            switch phase {
            case .done, .failed, .review: self?.open(pinned: true)
            default: break
            }
        }.store(in: &subscriptions)
        model.$prompt.receive(on: RunLoop.main).sink { [weak self] prompt in
            if prompt != nil { self?.open(pinned: true) }
        }.store(in: &subscriptions)
        // Notifications don't open the panel, except when the call's sound stops arriving: then it opens on them
        model.$showingNotices.receive(on: RunLoop.main).sink { [weak self] showing in
            if showing, self?.isOpen == false { self?.open(pinned: true) }
        }.store(in: &subscriptions)
        // Any change of content (the next phase, a caption line, a banner) can change the panel's size
        model.objectWillChange.merge(with: model.updates.objectWillChange)
            .debounce(for: .milliseconds(80), scheduler: RunLoop.main).sink { [weak self] _ in
                self?.refit()
            }.store(in: &subscriptions)
    }

    func toggle(at point: CGPoint, timestamp: TimeInterval? = nil) {
        let reachable = isOpen && window.isOnActiveSpace && window.occlusionState.contains(.visible)
            && window.screen?.frame.contains(point) == true && !NSApp.isHidden
        if reachable {
            close()
        } else {
            open(at: point, timestamp: timestamp)
        }
    }

    func open(pinned: Bool = false, at point: CGPoint? = nil, timestamp: TimeInterval? = nil) {
        presentation += 1
        anchor = point ?? (isOpen ? anchor : nil)
        openedAt = timestamp
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        pinnedUntil = pinned ? Date().addingTimeInterval(20) : nil
        if clickMonitor == nil {
            // Clicks in other apps only: a click on the icon toggles the panel, one inside it is the panel's own.
            // Mouse clicks need no permission, unlike keys
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                let timestamp = event.timestamp
                Task { @MainActor in self?.clickedElsewhere(at: timestamp) }
            }
        }
        model.panelOpen = true
        refit(show: true)
    }

    func close() {
        presentation += 1
        anchor = nil
        window.orderOut(nil)
        model.panelOpen = false
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }

    private func clickedElsewhere(at timestamp: TimeInterval) {
        // A global mouse-down delivered after the button's mouse-up belongs to the opening click.
        if let openedAt, timestamp <= openedAt { return }
        // Pinned with 📌 to follow the live captions, or just opened by itself
        if model.keepOpen && model.isRecording { return }
        if let pinnedUntil, Date() < pinnedUntil { return }
        close()
    }

    /// SwiftUI measures on the next pass. A queued resize must not reopen a dismissed panel.
    private func refit(show: Bool = false) {
        guard show || isOpen else { return }
        let token = presentation
        DispatchQueue.main.async { [self] in
            guard presentation == token, model.panelOpen else { return }
            let size = measurer.sizeThatFits(in: CGSize(width: 2000, height: 2000))
            guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else {
                AppLog.write("panel without a size")
                if show { close() }
                return
            }
            let frame = place(size)
            if frame != window.frame { window.setFrame(frame, display: true) }
            guard show else { return }
            window.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200)) { [weak self] in
                self?.checkPresentation(token)
            }
        }
    }

    private func checkPresentation(_ token: Int) {
        guard token == presentation, model.panelOpen else { return }
        if !window.isVisible || !window.isOnActiveSpace || !window.occlusionState.contains(.visible) {
            AppLog.write("panel not visible after opening, bringing it forward")
            if anchor != nil { NSApp.activate() }
            window.orderFrontRegardless()
        }
        AppLog.write("panel opened: visible \(window.isVisible), active space \(window.isOnActiveSpace), frame \(NSStringFromRect(window.frame))")
    }

    /// Keep a manual opening on the display where the user clicked, even if a preview
    /// or caption changes its size after the pointer has moved to another display.
    private func place(_ size: CGSize) -> CGRect {
        let clicked = anchor.flatMap { point in NSScreen.screens.first { $0.frame.contains(point) } }
        let screen = clicked ?? icon?.window?.screen ?? NSScreen.main ?? NSScreen.screens[0]
        var rect: CGRect?
        if let icon, let iconWindow = icon.window, MenuBarIcon.isVisible(icon) {
            rect = iconWindow.convertToScreen(icon.convert(icon.bounds, to: nil))
        }
        return PanelPlacement.frame(size: size, screen: screen.frame, visible: screen.visibleFrame,
                                    menuHeight: NSStatusBar.system.thickness, icon: rect,
                                    click: clicked == nil ? nil : anchor)
    }
}

struct PanelRootView: View {
    @ObservedObject var model: AppModel
    let onMenu: () -> Void

    var body: some View {
        PanelView(model: model, onMenu: onMenu).fixedSize()
    }
}

/// On a MacBook with the notch, macOS hides without a word the menu bar icons that find no room.
enum MenuBarIcon {
    static func isVisible(_ icon: NSStatusBarButton) -> Bool {
        guard let window = icon.window, window.isVisible, let screen = window.screen ?? NSScreen.main else { return false }
        guard let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else {
            return screen.frame.intersects(window.frame)
        }
        return left.intersects(window.frame) || right.intersects(window.frame)
    }

    /// In the app log, a few seconds after launch: if the icon is hidden, ⌃⌥N still opens the panel.
    static func report(_ icon: NSStatusBarButton?) {
        guard let icon, let window = icon.window else {
            AppLog.write("menu bar icon: no window")
            return
        }
        AppLog.write(isVisible(icon)
            ? "menu bar icon: visible"
            : "menu bar icon: HIDDEN by the notch (frame \(NSStringFromRect(window.frame))): use ⌃⌥N")
    }
}

/// A borderless panel that can take the keyboard (to type a task) while the app in front stays in front.
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
