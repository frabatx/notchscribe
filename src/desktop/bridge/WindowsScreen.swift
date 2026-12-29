import EngineCore
import Foundation

// One local snapshot per request. Pixels and OCR boxes never enter the
// transcript request or the meeting package. Only a lit tile can return a name.
struct WindowsScreen: Decodable {
    struct Line: Decodable {
        let text: String
        let x, y, width, height: Int
    }
    let width, height: Int
    let lines: [Line]
    private enum Failure: Error { case invalid }

    static func response(_ input: Data) throws -> Data {
        guard input.count >= 4 else { throw Failure.invalid }
        let length = Int(input.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
        guard length <= 128 * 1024, 4 + length < input.count else { throw Failure.invalid }
        let header = try JSONDecoder().decode(Self.self, from: input[4..<(4 + length)])
        guard (1...1600).contains(header.width), (1...1000).contains(header.height),
              input.count == 4 + length + header.width * header.height * 4,
              header.lines.count <= 256 else { throw Failure.invalid }
        let image = RGBAImage(width: header.width, height: header.height, pixels: Array(input.dropFirst(4 + length)))
        return try JSONEncoder().encode(["name": header.active(in: image) ?? ""])
    }

    private func active(in image: RGBAImage) -> String? {
        let labels = lines.filter {
            (0..<width).contains($0.x) && (0..<height).contains($0.y) &&
            (1...width - $0.x).contains($0.width) && (1...height - $0.y).contains($0.height) &&
            looksLikeTileLabel(cleanTileName($0.text))
        }
        guard !labels.isEmpty else { return nil }
        if let tile = ActiveSpeakerDetector.speakerTile(in: image) {
            let candidates = labels.filter {
                $0.x >= tile.minX && $0.x <= tile.minX + tile.width / 3 &&
                $0.y >= tile.maxY - min(80, tile.height / 3) && $0.y + $0.height <= tile.maxY &&
                $0.x + $0.width <= tile.maxX
            }
            return candidates.count == 1 ? cleanTileName(candidates[0].text) : nil
        }
        let badges = MeetSpeakerDetector.badges(in: image)
        guard badges.count == 1, let badge = badges.first else { return nil }
        let tiles = labels.filter { label in
            guard label.x < badge.minX, label.y > badge.maxY,
                  let edge = MeetSpeakerDetector.leftEdge(labelX: Double(label.x), labelY: Double(label.y),
                                                         below: badge, in: image) else { return false }
            let w = Double(badge.maxX - edge), h = Double(label.y + label.height - badge.minY)
            return h >= 2.5 * Double(badge.width) && w >= 0.75 * h && w <= 3.2 * h
        }
        guard let row = tiles.map(\.y).min() else { return nil }
        let nearest = tiles.filter { $0.y <= row + max(badge.width / 2, $0.height) }.max { $0.x < $1.x }
        return nearest.map { cleanTileName($0.text) }
    }
}
