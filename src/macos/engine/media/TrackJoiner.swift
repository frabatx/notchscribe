import AVFoundation
import EngineCore
import Foundation

/// Joins the pieces of a track into one file, each at its start, with silence where the recording stopped.
public enum TrackJoiner {
    public static func join(_ pieces: [(url: URL, start: Double)], to destination: URL) async throws {
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw EngineError.noAudio(destination.path)
        }
        for piece in pieces.sorted(by: { $0.start < $1.start }) {
            let asset = AVURLAsset(url: piece.url)
            guard let source = try await asset.loadTracks(withMediaType: .audio).first else { continue }
            let duration = try await asset.load(.duration)
            let end = track.timeRange.duration
            let start = CMTime(seconds: piece.start, preferredTimescale: 48_000)
            // Silence where the recording stopped; a piece that would overlap the one before goes right after it
            if CMTimeCompare(start, end) > 0 { track.insertEmptyTimeRange(CMTimeRange(start: end, end: start)) }
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: source, at: CMTimeMaximum(start, end))
        }
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw EngineError.noAudio(destination.path)
        }
        try? FileManager.default.removeItem(at: destination)
        try await session.export(to: destination, as: .m4a)
    }
}

/// Joins the pieces of a recording: mic.m4a and call.m4a become the whole call (what the engine, the voices and the
/// panel read), and the pieces are kept in pezzi/. Returns the number of pieces (1: nothing to join).
public func joinRecordingParts(_ package: MeetingPackage) async throws -> Int {
    let parts = package.parts()
    guard !parts.isEmpty else { return 1 }
    let fileManager = FileManager.default
    try fileManager.createDirectory(at: package.piecesFolder, withIntermediateDirectories: true)
    for (name, url) in [("mic", package.micURL(part:)), ("call", package.callURL(part:))] as [(String, (Int) -> URL)] {
        let pieces = ([(1, 0.0)] + parts.map { ($0.part, $0.start) })
            .map { (part: $0.0, url: url($0.0), start: $0.1) }
            .filter { fileManager.fileExists(atPath: $0.url.path) }
        guard !pieces.isEmpty else { continue }
        let joined = package.folder.appendingPathComponent("\(name)-unito.m4a")
        try await TrackJoiner.join(pieces.map { ($0.url, $0.start) }, to: joined)
        for piece in pieces {
            try fileManager.moveItem(at: piece.url, to: package.piecesFolder.appendingPathComponent("\(name)-\(piece.part).m4a"))
        }
        try fileManager.moveItem(at: joined, to: url(1))
    }
    return parts.count + 1
}
