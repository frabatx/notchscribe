// Build the app icon and the Finder background at native resolutions using AppKit.
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let iconset = output.appendingPathComponent("Notchscribe.iconset")

func color(_ rgb: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: 1)
}

func png(_ file: URL, width: Int, height: Int, scale: CGFloat, draw: () -> Void) throws {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: scale, y: scale)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    try bitmap.representation(using: .png, properties: [:])!.write(to: file)
}

func capsule(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> NSBezierPath {
    let radius = min(width, height) / 2
    return NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width, height: height),
                        xRadius: radius, yRadius: radius)
}

// A voice waveform turns into two lines of a note. Keep the strokes legible at 16 pt.
func icon() {
    let tile = NSBezierPath(roundedRect: NSRect(x: 96, y: 96, width: 832, height: 832),
                            xRadius: 192, yRadius: 192)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0x171632).withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 32
    shadow.shadowOffset = NSSize(width: 0, height: -19)
    shadow.set()
    color(0x402298).setFill()
    tile.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [color(0x7882ff), color(0x5642dc), color(0x321479)])!.draw(in: tile, angle: -65)
    tile.lineWidth = 6
    NSColor.white.withAlphaComponent(0.28).setStroke()
    tile.stroke()
    NSColor.white.setFill()
    for (index, height) in [84, 192, 306, 163, 238, 120, 74].enumerated() {
        let h = CGFloat(height)
        capsule(238 + CGFloat(index) * 81, 613 - h / 2, 62, h).fill()
    }
    capsule(238, 359, 548, 57).fill()
    color(0xc9d2ff).setFill()
    capsule(238, 250, 355, 57).fill()
}

func label(_ text: String, y: CGFloat, font: NSFont, ink: Int) {
    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color(ink)]
    let width = text.size(withAttributes: attributes).width
    text.draw(at: NSPoint(x: ((640 - width) / 2).rounded(), y: y), withAttributes: attributes)
}

// Finder places the two 112 pt icons at (158, 194) and (482, 194), measured from the top.
// Leave space at the bottom for Finder's title and optional tab bars.
let windowHeight = 420
func background() {
    let height = CGFloat(windowHeight)
    let center = height - 194
    NSGradient(colors: [color(0xe4e5ff), color(0xfafaff), color(0xf0f6ff)])!
        .draw(in: NSRect(x: 0, y: 0, width: 640, height: height), angle: 76)
    let name = CommandLine.arguments[2] == "desktop" ? "Notchscribe Desktop" : "notchscribe"
    label("Install \(name)", y: height - 77, font: .systemFont(ofSize: 30, weight: .bold), ink: 0x241d50)
    label("Drag \(name) into Applications.", y: height - 108, font: .systemFont(ofSize: 16), ink: 0x454161)
    let ink = color(0x5b4ac8)
    ink.setFill()
    for (index, height) in [8, 18, 30, 13, 22, 10].enumerated() {
        capsule(268 + CGFloat(index) * 9, center - CGFloat(height) / 2, 5, CGFloat(height)).fill()
    }
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 324, y: center))
    arrow.line(to: NSPoint(x: 372, y: center))
    arrow.move(to: NSPoint(x: 357, y: center + 15))
    arrow.line(to: NSPoint(x: 372, y: center))
    arrow.line(to: NSPoint(x: 357, y: center - 15))
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.lineWidth = 5
    ink.setStroke()
    arrow.stroke()
    label("Open the app from Applications, then look in the menu bar.", y: height - 323,
          font: .systemFont(ofSize: 14, weight: .medium), ink: 0x484267)
}

try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: false)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let file = "icon_\(size)x\(size)" + (scale == 2 ? "@2x.png" : ".png")
        try png(iconset.appendingPathComponent(file), width: pixels, height: pixels,
                scale: CGFloat(pixels) / 1024, draw: icon)
    }
}
if ["distribution", "desktop"].contains(CommandLine.arguments[2]) {
    for scale in [1, 2] {
        let file = scale == 1 ? "background.png" : "background@2x.png"
        try png(output.appendingPathComponent(file), width: 640 * scale, height: windowHeight * scale,
                scale: CGFloat(scale), draw: background)
    }
}
