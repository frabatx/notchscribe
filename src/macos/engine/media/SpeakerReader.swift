import CoreGraphics
import EngineCore
import Foundation

private extension PixelRect {
    var cgRect: CGRect { CGRect(x: minX, y: minY, width: width, height: height) }
}

extension MeetSpeakerDetector {
    /// The name of the person a badge belongs to. Names sit at the bottom-left of each tile, so the speaker's
    /// is on the first row of names below the badge, the nearest one to it, among the names with a real tile
    /// edge just left of them. That edge tells the speaker apart from the small self view drawn inside their
    /// tile (which only has an edge on its last rows) and from text of other apps on screen.
    public static func label(for bounds: PixelRect, in bitmap: RGBAImage, image: CGImage) -> (box: CGRect, name: String)? {
        let badge = bounds.cgRect
        let d = badge.width
        let area = CGRect(x: 0, y: badge.maxY, width: badge.maxX + d, height: CGFloat(bitmap.height) - badge.maxY).integral
        guard area.width > 0, area.height > 0, let crop = image.cropping(to: area) else { return nil }
        let labels = TextReader.lines(crop).compactMap { line -> (box: CGRect, name: String)? in
            let text = cleanTileName(line.text)
            guard looksLikeTileLabel(text) else { return nil }
            let box = CGRect(
                x: area.minX + line.box.minX * area.width, y: area.minY + (1 - line.box.maxY) * area.height,
                width: line.box.width * area.width, height: line.box.height * area.height)
            return box.minX < badge.minX && box.minY > badge.maxY ? (box, text) : nil
        }
        let tiles = labels.filter { label in
            guard let edge = leftEdge(labelX: label.box.minX, labelY: label.box.minY, below: bounds, in: bitmap) else { return false }
            let (width, height) = (badge.maxX - CGFloat(edge), label.box.maxY - badge.minY)
            // Shaped like one tile (landscape, Meet letterboxes phone video), not two side by side,
            // nor a strip of text across the screen
            return height >= 2.5 * d && width >= 0.75 * height && width <= 3.2 * height
        }
        guard let firstRow = tiles.map(\.box.minY).min() else { return nil }
        return tiles.filter { $0.box.minY <= firstRow + max(d / 2, $0.box.height) }.max { $0.box.minX < $1.box.minX }
    }
}

/// Who the call app shows as speaking, in Teams (purple border) or Google Meet (blue badge), wherever
/// the call is on screen. Keeps what it learned about the layout between frames.
public struct SpeakerReader {
    private var teamsNames = TileNameCache()
    /// Where each Meet tile writes its name, by badge position: the label is read again every time
    /// (tiles move around when people speak), but the full search runs once per layout
    private var meetLabels: [String: (box: CGRect, name: String)] = [:]
    /// When the full search last failed at a badge position: it is tried again only every few looks
    private var failedSearches: [String: Int] = [:]
    /// How often a badge was seen at each position: one that never goes away is not a voice
    /// (e.g. a light blue avatar of someone with the camera off)
    private var badgeSightings: [String: Int] = [:]
    private var looks = 0

    public init() {}

    public mutating func speaker(in bitmap: RGBAImage, image: CGImage) -> String? {
        looks += 1
        if let tile = ActiveSpeakerDetector.speakerTile(in: bitmap), let name = teamsNames.name(for: tile.cgRect, in: image) {
            return name
        }
        for badge in MeetSpeakerDetector.badges(in: bitmap) {
            let key = [badge.cgRect.midX, badge.cgRect.midY].map { String(Int($0) / 24) }.joined(separator: ",")
            badgeSightings[key, default: 0] += 1
            if looks >= 30, Double(badgeSightings[key]!) > 0.9 * Double(looks) { continue }
            // Same name read again at the same place: no full search (tiles move when people speak, so a
            // different name here means a new layout, and the full search tells whose tile it is now)
            if let known = meetLabels[key], let name = Self.read(known.box, in: image), samePerson(name, known.name) {
                return known.name
            }
            if let failed = failedSearches[key], looks - failed < 10 { continue }
            if let label = MeetSpeakerDetector.label(for: badge, in: bitmap, image: image) {
                meetLabels[key] = label
                failedSearches[key] = nil
                return label.name
            }
            failedSearches[key] = looks
        }
        return nil
    }

    private static func read(_ box: CGRect, in image: CGImage) -> String? {
        guard let crop = image.cropping(to: box.insetBy(dx: -box.height, dy: -box.height / 2).integral) else { return nil }
        return TextReader.read(crop).map(cleanTileName).first(where: looksLikeName)
    }
}
