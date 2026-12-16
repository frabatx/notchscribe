import Foundation

/// Finds who Google Meet shows as speaking: a light blue badge with dark bars that move with the voice,
/// at the top-right corner of the person's tile. The name is written at the tile's bottom-left.
public enum MeetSpeakerDetector {
    /// Light blue of the badge (#A8C7FA in Meet's dark theme), loose enough for video compression
    static func isBadge(_ r: Int, _ g: Int, _ b: Int) -> Bool {
        b >= 215 && (115...210).contains(r) && (155...230).contains(g) && b - r >= 35 && b - g >= 12
    }

    /// Dark navy of the bars inside the badge
    static func isBar(_ r: Int, _ g: Int, _ b: Int) -> Bool {
        r < 80 && g < 100 && b >= 40 && b - r >= 25
    }

    /// Dark: Meet's background and the gaps between tiles (tinted by the blue border next to them once compressed)
    static func isDark(_ pixel: Pixel) -> Bool {
        (pixel.r * 30 + pixel.g * 59 + pixel.b * 11) / 100 <= 90 && max(pixel.r, pixel.g, pixel.b) <= 130
    }

    typealias Pixel = (r: Int, g: Int, b: Int)

    static func pixel(_ image: RGBAImage, _ x: Int, _ y: Int) -> Pixel {
        let i = (y * image.width + x) * 4
        return (Int(image.pixels[i]), Int(image.pixels[i + 1]), Int(image.pixels[i + 2]))
    }

    /// The badges in pixel coordinates (top-left origin): usually one, two when people talk over each other.
    public static func badges(in image: RGBAImage) -> [PixelRect] {
        let (w, h) = (image.width, image.height)
        let step = 2
        let (gw, gh) = (w / step, h / step)
        var mask = [Bool](repeating: false, count: gw * gh)
        image.pixels.withUnsafeBufferPointer { p in
            for gy in 0..<gh {
                for gx in 0..<gw {
                    let i = (gy * step * w + gx * step) * 4
                    mask[gy * gw + gx] = isBadge(Int(p[i]), Int(p[i + 1]), Int(p[i + 2]))
                }
            }
        }

        // About 24 points across: 1-4 % of the frame width, whatever the screen and the scaling
        let minSide = max(12, w / 110)
        let maxSide = max(minSide * 2, w / 25)
        var seen = [Bool](repeating: false, count: gw * gh)
        var badges: [PixelRect] = []
        for start in mask.indices where mask[start] && !seen[start] {
            var stack = [start]
            seen[start] = true
            var (minX, minY, maxX, maxY, cells) = (gw, gh, 0, 0, 0)
            while let cell = stack.popLast() {
                let (x, y) = (cell % gw, cell / gw)
                cells += 1
                (minX, minY, maxX, maxY) = (min(minX, x), min(minY, y), max(maxX, x), max(maxY, y))
                for next in [x + 1 < gw ? cell + 1 : -1, x > 0 ? cell - 1 : -1, y + 1 < gh ? cell + gw : -1, y > 0 ? cell - gw : -1]
                where next >= 0 && mask[next] && !seen[next] {
                    seen[next] = true
                    stack.append(next)
                }
            }
            let rect = PixelRect(x: minX * step, y: minY * step, width: (maxX - minX + 1) * step, height: (maxY - minY + 1) * step)
            // A disc: as tall as wide, light blue for most of its box, with the bars inside
            guard rect.width >= minSide, rect.width <= maxSide,
                  abs(rect.width - rect.height) <= max(4, rect.width / 4)
            else { continue }
            let fill = Double(cells) / Double((maxX - minX + 1) * (maxY - minY + 1))
            guard (0.3...0.85).contains(fill), hasBars(image, in: rect) else { continue }
            badges.append(rect)
        }
        return badges
    }

    /// Two to four dark marks side by side in the middle of the disc: the bars (dots when the voice is soft).
    static func hasBars(_ image: RGBAImage, in badge: PixelRect) -> Bool {
        let dx = Int(Double(badge.width) * 0.15), dy = Int(Double(badge.height) * 0.15)
        var columns: [Bool] = []
        var (bars, total) = (0, 0)
        for x in (badge.minX + dx)..<min(image.width, badge.maxX - dx) {
            var dark = false
            for y in (badge.minY + dy)..<min(image.height, badge.maxY - dy) {
                let i = (y * image.width + x) * 4
                total += 1
                if isBar(Int(image.pixels[i]), Int(image.pixels[i + 1]), Int(image.pixels[i + 2])) {
                    bars += 1
                    dark = true
                }
            }
            columns.append(dark)
        }
        let groups = zip(columns, [false] + columns).filter { $0 && !$1 }.count
        let share = Double(bars) / Double(max(total, 1))
        return (2...4).contains(groups) && (0.04...0.5).contains(share)
    }

    /// Where the tile of a label starts: the nearest vertical line left of the label that is either the edge
    /// of a tile on Meet's dark background (dark just outside it on nearly every row: dark video inside the
    /// tile can hide the edge itself on many rows), or a sharp cut on most rows (a tile drawn over another).
    package static func leftEdge(labelX: Double, labelY: Double, below badge: PixelRect, in image: RGBAImage) -> Int? {
        let (top, bottom) = (badge.maxY, Int(labelY))
        guard bottom - top >= 8 else { return nil }
        let rows = Array(stride(from: top, to: bottom, by: max(1, (bottom - top) / 16)))
        let right = Int(labelX) - 1
        let left = max(3, Int(labelX - 1.5 * Double(badge.width)))
        guard right > left else { return nil }

        func difference(_ a: Pixel, _ b: Pixel) -> Int { abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b) }
        var edges = Array(repeating: Set<Int>(), count: rows.count)
        var cuts = Array(repeating: Set<Int>(), count: rows.count)
        var darkOutside = Array(repeating: Set<Int>(), count: rows.count)
        for (row, y) in rows.enumerated() {
            for x in left...right {
                let here = pixel(image, x, y)
                let outside = (1...3).allSatisfy { isDark(pixel(image, x - $0, y)) }
                if outside { darkOutside[row].insert(x) }
                if outside && !isDark(here) { edges[row].insert(x) }
                if difference(here, pixel(image, x - 2, y)) > 90 { cuts[row].insert(x) }
            }
        }
        func rowsShowing(_ marks: [Set<Int>], near x: Int) -> Int {
            marks.filter { !$0.isDisjoint(with: x - 1...x + 1) }.count
        }
        for x in stride(from: right, through: left, by: -1) {
            if rowsShowing(edges, near: x) * 4 >= rows.count,
               darkOutside.filter({ $0.contains(x) }).count * 10 >= rows.count * 9 {
                return x
            }
            if rowsShowing(cuts, near: x) * 10 >= rows.count * 6 { return x }
        }
        return nil
    }
}
