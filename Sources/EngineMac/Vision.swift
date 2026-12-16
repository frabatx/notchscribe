import CoreGraphics
import EngineCore
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

extension RGBAImage {
    public init?(_ image: CGImage) {
        var buffer = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard drawn else { return nil }
        self.init(width: image.width, height: image.height, pixels: buffer)
    }
}

/// On-device text recognition (Apple Vision).
public enum TextReader {
    public struct Line: Sendable {
        public var text: String
        /// Normalized box, origin at the bottom-left as Vision reports it
        public var box: CGRect
    }

    public static func lines(_ image: CGImage) -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["it-IT", "en-US"]
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { observation in
            observation.topCandidates(1).first.map { Line(text: $0.string, box: observation.boundingBox) }
        }
    }

    public static func read(_ image: CGImage) -> [String] {
        lines(image).map(\.text)
    }

    /// Screen text without the macOS menu bar and Dock, the largest lines (slide titles first),
    /// and every line that looks like a person's name (window titles and tile labels included).
    public static func screenText(_ image: CGImage, headlines: Int = 4)
        -> (lines: [String], headlines: [String], people: [String])
    {
        let all = lines(image)
        let content = all.filter { $0.box.maxY < 0.965 && $0.box.minY > 0.06 }
        let largest = content.sorted { $0.box.height > $1.box.height }.prefix(headlines)
        let people = Set(all.map(\.text).filter(looksLikePersonName))
        return (content.map(\.text), largest.map(\.text), Array(people))
    }
}

/// Remembers the name shown in each tile position, so OCR runs once per layout instead of every frame.
public struct TileNameCache {
    private var names: [String: String] = [:]

    public init() {}

    public mutating func name(for tile: CGRect, in image: CGImage) -> String? {
        let key = [tile.minX, tile.minY, tile.width, tile.height].map { String(Int($0) / 16) }.joined(separator: ",")
        if let cached = names[key] { return cached }
        // Teams writes the name at the bottom-left of the tile
        let label = CGRect(x: tile.minX, y: tile.minY + tile.height * 0.7, width: tile.width * 0.8, height: tile.height * 0.3)
        guard let crop = image.cropping(to: label.integral),
              let name = TextReader.read(crop).map(cleanTileName).first(where: looksLikeName)
        else { return nil }
        names[key] = name
        return name
    }
}

public func loadImage(_ url: URL) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
}

/// Reads the screenshots of a meeting package: their text, and the people whose names stayed on screen.
public enum FrameReader {
    public static func read(_ package: MeetingPackage) -> (frames: [Frame], participants: [String], namesSeen: [String]) {
        var frames: [Frame] = []
        var people: [String: Int] = [:]
        for entry in MeetingPackage.readLines(FrameEntry.self, from: package.framesURL) {
            autoreleasepool {
                guard let image = loadImage(package.folder.appendingPathComponent(entry.file)) else { return }
                let text = TextReader.screenText(image)
                text.people.forEach { people[$0, default: 0] += 1 }
                frames.append(Frame(time: entry.time, file: entry.file, lines: text.lines, headlines: text.headlines))
            }
        }
        let minimum = max(2, frames.count / 4)
        return (frames, people.filter { $0.value >= minimum }.keys.sorted(), people.keys.sorted())
    }
}

public func writeJPEG(_ image: CGImage, to url: URL, quality: Double = 0.8) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}
