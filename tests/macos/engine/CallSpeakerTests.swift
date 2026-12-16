import CoreGraphics
import CoreText
import EngineCore
import EngineMac
import Foundation
import Testing

@Suite struct CallSpeakerTests {
    struct Tile {
        var rect: CGRect
        var name: String
        var color: (CGFloat, CGFloat, CGFloat)
        var speaking = false
    }

    /// A Google Meet window: dark background, tiles with the name at their bottom-left, and the light blue
    /// "is speaking" badge with its dark bars at the top-right of the speaking tile. Later tiles are drawn on top.
    func meet(_ tiles: [Tile]) -> (CGImage, RGBAImage) {
        let (w, h) = (1600, 900)
        let context = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Top-left origin, as on screen
        context.translateBy(x: 0, y: CGFloat(h))
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(red: 32 / 255, green: 33 / 255, blue: 36 / 255, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        for tile in tiles {
            context.setFillColor(red: tile.color.0 / 255, green: tile.color.1 / 255, blue: tile.color.2 / 255, alpha: 1)
            context.addPath(CGPath(roundedRect: tile.rect, cornerWidth: 12, cornerHeight: 12, transform: nil))
            context.fillPath()

            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 22, nil)
            let text = NSAttributedString(string: tile.name, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 1, alpha: 1),
            ])
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.textPosition = CGPoint(x: tile.rect.minX + 16, y: tile.rect.maxY - 16)
            CTLineDraw(CTLineCreateWithAttributedString(text), context)

            guard tile.speaking else { continue }
            let center = CGPoint(x: tile.rect.maxX - 30, y: tile.rect.minY + 30)
            context.setFillColor(red: 168 / 255, green: 199 / 255, blue: 250 / 255, alpha: 1)
            context.fillEllipse(in: CGRect(x: center.x - 17, y: center.y - 17, width: 34, height: 34))
            context.setFillColor(red: 0, green: 29 / 255, blue: 83 / 255, alpha: 1)
            for (dx, height) in [(-8.0, 10.0), (0.0, 16.0), (8.0, 10.0)] {
                context.fill(CGRect(x: center.x + dx - 2.5, y: center.y - height / 2, width: 5, height: height))
            }
        }
        let image = context.makeImage()!
        return (image, RGBAImage(image)!)
    }

    func speaker(_ tiles: [Tile]) -> String? {
        let (image, bitmap) = meet(tiles)
        var reader = SpeakerReader()
        return reader.speaker(in: bitmap, image: image)
    }

    @Test func gridSpeakerIsTheTileWithTheBadge() {
        var lucio = Tile(rect: CGRect(x: 60, y: 120, width: 700, height: 400), name: "Lucio Cavallin", color: (130, 115, 100))
        var marco = Tile(rect: CGRect(x: 780, y: 120, width: 700, height: 400), name: "Marco Rossi", color: (100, 120, 140))
        marco.speaking = true
        #expect(speaker([lucio, marco]) == "Marco Rossi")
        (lucio.speaking, marco.speaking) = (true, false)
        #expect(speaker([lucio, marco]) == "Lucio Cavallin")
        lucio.speaking = false
        #expect(speaker([lucio, marco]) == nil)
    }

    @Test func selfViewInsideTheOtherTileIsToldApart() {
        // A two-person call: the other person fills the window, your own small view sits in their tile's corner
        var other = Tile(rect: CGRect(x: 60, y: 60, width: 1480, height: 780), name: "Lucio Cavallin", color: (130, 115, 100))
        var me = Tile(rect: CGRect(x: 1200, y: 620, width: 320, height: 200), name: "Ferruccio Bellanti", color: (70, 110, 170))
        other.speaking = true
        #expect(speaker([other, me]) == "Lucio Cavallin")
        (other.speaking, me.speaking) = (false, true)
        #expect(speaker([other, me]) == "Ferruccio Bellanti")
    }

    @Test func badgeNeedsItsBars() {
        // A plain light blue disc (an avatar, a button) is not the "is speaking" badge
        let (_, bitmap) = meet([Tile(rect: CGRect(x: 60, y: 120, width: 700, height: 400), name: "Lucio Cavallin", color: (130, 115, 100))])
        var pixels = bitmap.pixels
        for y in 140..<174 {
            for x in 700..<734 where (x - 717) * (x - 717) + (y - 157) * (y - 157) <= 17 * 17 {
                let i = (y * bitmap.width + x) * 4
                (pixels[i], pixels[i + 1], pixels[i + 2]) = (168, 199, 250)
            }
        }
        #expect(MeetSpeakerDetector.badges(in: RGBAImage(width: bitmap.width, height: bitmap.height, pixels: pixels)).isEmpty)
    }

    @Test func tileLabelsAndRereads() {
        #expect(looksLikeTileLabel("Ferruccio B..."))
        #expect(looksLikeTileLabel("Lucio Cavallin"))
        #expect(!looksLikeTileLabel("M Inbo"))
        #expect(!looksLikeTileLabel("Sorry, something went wrong. You"))
        #expect(samePerson("ucio Cavallin", "Lucio Cavallin"))
        #expect(samePerson("Ferruccio B...", "Ferruccio Bellanti"))
        #expect(!samePerson("Ferruccio B...", "Lucio Cavallin"))
    }
}
