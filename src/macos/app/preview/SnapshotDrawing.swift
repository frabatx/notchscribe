import AppKit
import SwiftUI
import WidgetFeed

/// Rendering only. Each delegate supplies its own data and output folder.
@MainActor
protocol SnapshotDrawing {
    var folder: URL { get }
}

extension SnapshotDrawing {
    @discardableResult
    func shoot(_ view: some View, look: NSAppearance.Name, name: String?, wait: Double = 1) async -> CGImage? {
        let host = NSHostingView(rootView: view.fixedSize())
        let size = host.fittingSize
        let window = NSWindow(
            contentRect: NSRect(x: -8000, y: -8000, width: size.width, height: size.height), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: look)
        let background = NSView(frame: NSRect(origin: .zero, size: size))
        background.wantsLayer = true
        background.layer?.backgroundColor = look == .darkAqua ? CGColor(gray: 0.16, alpha: 1) : CGColor(gray: 0.95, alpha: 1)
        host.frame = background.bounds
        host.autoresizingMask = [.width, .height]
        background.addSubview(host)
        window.contentView = background
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        try? await Task.sleep(for: .seconds(wait))
        background.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        guard let rep = background.bitmapImageRepForCachingDisplay(in: background.bounds) else { return nil }
        background.cacheDisplay(in: background.bounds, to: rep)
        guard let image = rep.cgImage else { return nil }
        if let name { write(image, name: name) }
        return image
    }

    func widget(_ list: TodayList, size: BoardWidgetSize) -> some View {
        let frame: CGSize = switch size {
        case .small: CGSize(width: 164, height: 164)
        case .medium: CGSize(width: 344, height: 164)
        case .large: CGSize(width: 344, height: 344)
        }
        return BoardWidgetView(list: list, date: Date(), size: size)
            .padding(16)
            .frame(width: frame.width, height: frame.height)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.background))
            .padding(12)
    }

    func write(_ image: CGImage, name: String) {
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
    }
}
