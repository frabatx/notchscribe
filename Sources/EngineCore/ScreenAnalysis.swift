import Foundation

/// Bounds in the original bitmap, with an exclusive right and bottom edge.
public struct PixelRect: Equatable, Sendable {
    public let minX: Int
    public let minY: Int
    public let width: Int
    public let height: Int
    public var maxX: Int { minX + width }
    public var maxY: Int { minY + height }

    public init(x: Int, y: Int, width: Int, height: Int) {
        minX = x
        minY = y
        self.width = width
        self.height = height
    }
}

/// An 8-bit RGBA bitmap with rows stored top to bottom.
public struct RGBAImage: Sendable {
    public let width: Int
    public let height: Int
    public var pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// A size×size grayscale thumbnail, used to tell whether the screen changed.
    public func grayThumbnail(size: Int = 64) -> [UInt8] {
        var thumb = [UInt8](repeating: 0, count: size * size)
        pixels.withUnsafeBufferPointer { p in
            for ty in 0..<size {
                for tx in 0..<size {
                    let (y0, y1) = (ty * height / size, max((ty + 1) * height / size, ty * height / size + 1))
                    let (x0, x1) = (tx * width / size, max((tx + 1) * width / size, tx * width / size + 1))
                    var sum = 0
                    var count = 0
                    // Sparse sampling is enough for a change detector
                    for y in stride(from: y0, to: y1, by: 2) {
                        for x in stride(from: x0, to: x1, by: 2) {
                            let i = (y * width + x) * 4
                            sum += (Int(p[i]) * 299 + Int(p[i + 1]) * 587 + Int(p[i + 2]) * 114) / 1000
                            count += 1
                        }
                    }
                    thumb[ty * size + tx] = UInt8(sum / max(count, 1))
                }
            }
        }
        return thumb
    }
}

/// 1 for identical thumbnails, 0 for opposite ones (same measure as vidscribe's frame dedup).
public func similarity(_ a: [UInt8], _ b: [UInt8]) -> Double {
    guard a.count == b.count, !a.isEmpty else { return 0 }
    let diff = zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
    return 1 - Double(diff) / Double(a.count * 255)
}

/// Finds the Teams tile outlined in purple, which is how Teams marks the person currently talking.
public enum ActiveSpeakerDetector {
    struct Run {
        var y: Int
        var x0: Int
        var x1: Int
    }

    static func isHighlight(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Bool {
        let (r, g, b) = (Int(r), Int(g), Int(b))
        return b > 190 && r > 80 && r < 210 && g < 185 && b - g > 40 && b - r > 30
    }

    /// The outlined tile in pixel coordinates (top-left origin), or nil when nobody is highlighted.
    public static func speakerTile(in image: RGBAImage) -> PixelRect? {
        let (w, h) = (image.width, image.height)
        let minRun = max(60, w / 24)
        var runs: [Run] = []
        image.pixels.withUnsafeBufferPointer { p in
            for y in 0..<h {
                var start = -1
                for x in 0...w {
                    let lit: Bool
                    if x < w {
                        let i = (y * w + x) * 4
                        lit = isHighlight(p[i], p[i + 1], p[i + 2])
                    } else {
                        lit = false
                    }
                    if lit {
                        if start < 0 { start = x }
                    } else if start >= 0 {
                        if x - start >= minRun { runs.append(Run(y: y, x0: start, x1: x - 1)) }
                        start = -1
                    }
                }
            }
        }
        guard runs.count >= 2 else { return nil }

        // A tile outline is a top and a bottom edge over the same columns, joined by purple sides, hollow inside
        var best: PixelRect?
        for (index, top) in runs.enumerated() {
            for bottom in runs[(index + 1)...] where bottom.y - top.y >= minRun / 2 && bottom.y - top.y < h * 95 / 100 {
                guard abs(bottom.x0 - top.x0) <= 6, abs(bottom.x1 - top.x1) <= 6 else { continue }
                let rect = PixelRect(x: top.x0, y: top.y, width: top.x1 - top.x0 + 1, height: bottom.y - top.y + 1)
                if (best.map { rect.width * rect.height <= $0.width * $0.height } ?? false) { continue }
                guard sideCoverage(image, x: top.x0, from: top.y, to: bottom.y) >= 0.8,
                      sideCoverage(image, x: top.x1 - 3, from: top.y, to: bottom.y) >= 0.8,
                      interiorShare(image, rect) < 0.2
                else { continue }
                best = rect
            }
        }
        return best
    }

    private static func sideCoverage(_ image: RGBAImage, x: Int, from top: Int, to bottom: Int) -> Double {
        guard bottom - top > 6 else { return 0 }
        var hits = 0
        for y in (top + 3)..<(bottom - 2) {
            for dx in 0...3 where x + dx >= 0 && x + dx < image.width {
                let i = (y * image.width + x + dx) * 4
                if isHighlight(image.pixels[i], image.pixels[i + 1], image.pixels[i + 2]) {
                    hits += 1
                    break
                }
            }
        }
        return Double(hits) / Double(bottom - top - 5)
    }

    private static func interiorShare(_ image: RGBAImage, _ rect: PixelRect) -> Double {
        let dx = Double(rect.width) * 0.2, dy = Double(rect.height) * 0.2
        var (hits, count) = (0, 0)
        for y in stride(from: Int(Double(rect.minY) + dy), to: Int(Double(rect.maxY) - dy), by: 4) {
            for x in stride(from: Int(Double(rect.minX) + dx), to: Int(Double(rect.maxX) - dx), by: 4) {
                let i = (y * image.width + x) * 4
                if isHighlight(image.pixels[i], image.pixels[i + 1], image.pixels[i + 2]) { hits += 1 }
                count += 1
            }
        }
        return count == 0 ? 1 : Double(hits) / Double(count)
    }
}
