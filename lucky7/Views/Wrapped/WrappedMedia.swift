// Views/Wrapped/WrappedMedia.swift
// Gets the person's videos and numbers ready for the ride, and makes the year timelapse.

import AVFoundation
import CoreImage
import UIKit
import Vision

/// Pictures taken from one session video.
nonisolated struct WrappedClip: @unchecked Sendable {
    let url: URL
    let recorded: Date
    let pictures: [CGImage]
    /// How the video has to be turned to be upright. `.up` for almost every video.
    let turn: CGImagePropertyOrientation

    /// The same turn for a video layer.
    var angle: CGFloat { turn == .up ? 0 : turn == .right ? .pi / 2 : -.pi / 2 }

    enum Failure: Error { case black }

    /// Evenly spaced pictures. `side` is the longest side in pixels.
    static func read(_ url: URL, recorded: Date, count: Int, side: CGFloat) async throws -> WrappedClip {
        let asset = AVURLAsset(url: url), length = try await asset.load(.duration).seconds
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: side, height: side)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        let times = (0..<count).map { CMTime(seconds: length * (Double($0) + 0.5) / Double(count), preferredTimescale: 600) }
        var pictures: [CGImage] = []
        for await result in generator.images(for: times) { pictures.append(try result.image) }
        try Task.checkCancellation()   // closing Wrapped ends the loop early, with only some of the pictures

        // a session of a second or less can end before the camera shows anything
        guard !pictures.allSatisfy(isBlack) else { throw Failure.black }

        let turn = try uprightTurn(pictures)
        guard turn != .up else { return WrappedClip(url: url, recorded: recorded, pictures: pictures, turn: .up) }
        let context = CIContext()
        let turned = pictures.map { picture in
            let image = CIImage(cgImage: picture).oriented(turn)
            return context.createCGImage(image, from: image.extent)!
        }
        return WrappedClip(url: url, recorded: recorded, pictures: turned, turn: turn)
    }

    /// Not even one light spot. A dark room still has a lamp or a screen in it.
    private static func isBlack(_ picture: CGImage) -> Bool {
        let image = CIImage(cgImage: picture)
        let brightest = image.applyingFilter("CIAreaMaximum", parameters: [kCIInputExtentKey: CIVector(cgRect: image.extent)])
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext().render(brightest, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return pixel[0...2].max()! < 50
    }

    /// Some older videos were saved sideways. Faces tell which way is up. No clear answer means leave it alone.
    private static func uprightTurn(_ pictures: [CGImage]) throws -> CGImagePropertyOrientation {
        #if targetEnvironment(simulator)
        return .up   // face detection doesn't run in the simulator
        #else
        var score: [CGImagePropertyOrientation: Float] = [.up: 0, .left: 0, .right: 0]
        for i in stride(from: 0, to: pictures.count, by: max(1, pictures.count / 8)) {
            for way in score.keys {
                let find = VNDetectFaceCaptureQualityRequest()
                try VNImageRequestHandler(cgImage: pictures[i], orientation: way).perform([find])
                let faces = (find.results ?? []).filter { abs($0.roll?.floatValue ?? 0) < 0.8 }
                score[way]! += faces.reduce(0) { $0 + ($1.faceCaptureQuality ?? 0) }
            }
        }
        let best = score.max { $0.value < $1.value }!
        return best.key != .up && best.value > 1 && best.value > score[.up]! * 2 ? best.key : .up
        #endif
    }
}

struct WrappedMedia {
    let content: RideContent
    /// Longest session first.
    let clips: [WrappedClip]
    /// Three moments of the longest session, for the line under it.
    let longest: [CGImage]

    /// The three on the persona card. Its spots are tall, so landscape videos only when there's nothing else.
    var cardClips: [WrappedClip] {
        let tall = clips.filter { $0.pictures[0].height >= $0.pictures[0].width }
        let wide = clips.filter { $0.pictures[0].height < $0.pictures[0].width }
        return Array((tall + wide).prefix(3))
    }

    static func load(_ year: YearWrapped, renderer: RideRenderer) async -> WrappedMedia {
        let sessions = year.sessions.sorted { $0.focusDuration() > $1.focusDuration() }
        // 24 windows, so more videos than that would never be seen
        let videos = Array(sessions.compactMap { s in video(s).map { (url: $0, recorded: s.startTime) } }.prefix(24))

        // Three at a time: quick, without filling the memory.
        var clips: [URL: WrappedClip] = [:], longest: WrappedClip?
        await withTaskGroup(of: (URL, WrappedClip?).self) { group in
            func add(_ i: Int) {
                let v = videos[i], side: CGFloat = i < 6 ? 540 : 320   // three of the first ones also go on the persona card, which is much bigger
                group.addTask { (v.url, await clip(v.url, v.recorded, count: 16, side: side)) }
            }
            for i in videos.indices.prefix(3) { add(i) }
            var next = 3
            for await (url, clip) in group {
                clips[url] = clip
                if next < videos.count {
                    add(next)
                    next += 1
                }
            }
        }
        if let url = video(year.longestSession) { longest = await clip(url, year.longestSession.startTime, count: 40, side: 640) }
        let found = videos.compactMap { clips[$0.url] }

        // Landscape videos go in the wide spots and portrait ones in the tall spots, as long as there are any.
        var wide: [MTLTexture] = [], tall: [MTLTexture] = []
        for clip in found {
            let texture = renderer.texture(clip.pictures)
            if texture.width > texture.height { wide.append(texture) } else { tall.append(texture) }
        }
        if found.isEmpty {
            for s in sessions.prefix(24) {
                wide.append(card(s, wide: true, renderer))
                tall.append(card(s, wide: false, renderer))
            }
        }
        if wide.isEmpty { wide = tall }
        if tall.isEmpty { tall = wide }

        var usedWide = 0, usedTall = 0
        func spot(_ q: RideTrack.Quad) -> MTLTexture {
            if RideTrack.shape(q) > 1 {
                usedWide += 1
                return wide[(usedWide - 1) % wide.count]
            }
            usedTall += 1
            return tall[(usedTall - 1) % tall.count]
        }
        let windows = renderer.track.train.map { spot($0.corners) }
        let billboards = renderer.track.billboards.map { spot($0.corners) }

        let count = year.sessions.count
        let content = RideContent(
            hours: renderer.texture([RideText.road([(year.hours, 0.72, 1), ("focusing", 0.28, 0.56)])]),
            sessions: renderer.texture([RideText.road(count == 1 ? [("once", 0.72, 0.8), ("and it counts", 0.28, 0.7)] : [("\(count) times", 0.72, 1), ("this year", 0.28, 0.56)])]),
            sign: renderer.texture([RideText.sign(year.comebacks == 1 ? "GO" : "\(year.comebacks)")]),
            windows: windows,
            billboards: billboards,
            longest: longest.map { renderer.texture($0.pictures) } ?? card(year.longestSession, wide: false, renderer)
        )
        return WrappedMedia(content: content, clips: found, longest: longest.map { [$0.pictures[8], $0.pictures[20], $0.pictures[32]] } ?? [])
    }

    /// The session's clean video. Old masters have the title burned in, so those use the raw clip if it's still there.
    private static func video(_ session: Session) -> URL? {
        guard let url = WrapStorage.resolveVideoURL(session.wrappedVideoPath) else { return nil }
        return WrapStorage.sessionMasterContainsMetadata(url) ? WrapStorage.resolveVideoURL(session.rawClipPath) : url
    }

    /// A video that can't be read or is all black is treated like a missing one, so one bad file doesn't stop the whole Wrapped.
    private nonisolated static func clip(_ url: URL, _ recorded: Date, count: Int, side: CGFloat) async -> WrappedClip? {
        do {
            return try await WrappedClip.read(url, recorded: recorded, count: count, side: side)
        } catch {
            print("WrappedMedia: leaving out \(url.lastPathComponent): \(error)")
            return nil
        }
    }

    private static func card(_ s: Session, wide: Bool, _ renderer: RideRenderer) -> MTLTexture {
        renderer.texture([RideText.sessionCard(s.title.isEmpty ? "Untitled Session" : s.title, TimeFormatter.shortDuration(s.focusDuration()), wide: wide)])
    }
}

/// The "2026 Rewind" timelapse: a moment from up to 16 sessions, oldest first. 20 seconds at most, the longest video an Instagram Story takes.
enum WrappedYearVideo {
    private static let sliceSeconds = 1.25

    enum Failure: Error { case sliceFailed(String), stitchFailed }

    /// Everything made here goes in one folder, so it's easy to throw away.
    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Wrapped", isDirectory: true)

    fileprivate static func newFile() throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(UUID().uuidString).mp4")
    }

    static func cleanUp() {
        // not there when no timelapse was made
        try? FileManager.default.removeItem(at: folder)
    }

    static func slices(from clips: [WrappedClip]) async throws -> [URL] {
        let picked = clips.prefix(16).sorted { $0.recorded < $1.recorded }
        var made: [URL] = []
        for clip in picked {
            try Task.checkCancellation()
            let turned = try await upright(clip), out = try newFile()
            let ok = await ExportEngine.shared.generateCleanSlice(rawVideoURL: turned, sliceSeconds: sliceSeconds, outputURL: out)
            if turned != clip.url { try FileManager.default.removeItem(at: turned) }
            guard ok else { throw Failure.sliceFailed(clip.url.lastPathComponent) }
            made.append(out)
        }
        return made
    }

    static func stitch(_ slices: [URL], hours: String, line: String) async throws -> URL {
        let out = try newFile()
        let overlay = ExportEngine.WrappedVideoOverlay(header: "\(YearWrapped.year) Rewind", duration: hours, subtitle: line)
        guard await ExportEngine.shared.generatePeriodWrap(clipURLs: slices, overlay: overlay, maxDurationSeconds: sliceSeconds * Double(slices.count), outputURL: out) else { throw Failure.stitchFailed }
        return out
    }

    /// The same video, marked to be shown the right way up. Nothing is encoded again.
    private static func upright(_ clip: WrappedClip) async throws -> URL {
        guard clip.turn != .up else { return clip.url }
        let asset = AVURLAsset(url: clip.url), movie = AVMutableComposition()
        let source = try await asset.loadTracks(withMediaType: .video)[0]
        let track = movie.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        try track.insertTimeRange(CMTimeRange(start: .zero, duration: try await asset.load(.duration)), of: source, at: .zero)
        track.preferredTransform = try await source.load(.preferredTransform).concatenating(CGAffineTransform(rotationAngle: clip.angle))
        let out = try newFile()
        try await AVAssetExportSession(asset: movie, presetName: AVAssetExportPresetPassthrough)!.export(to: out, as: .mp4)
        return out
    }
}

/// The persona card with its videos playing, for sharing.
enum WrappedPersonaVideo {
    private static let length = CMTime(seconds: 10, preferredTimescale: 600)

    /// `card` is a picture of 1080 x 1920 with holes in it. The videos play behind the holes.
    static func make(card: CGImage, clips: [WrappedClip]) async throws -> URL {
        let size = CGSize(width: card.width, height: card.height), k = size.width / WrappedPersonaCard.size.width
        let movie = AVMutableComposition()
        var layers: [AVVideoCompositionLayerInstruction] = []

        for (clip, spot) in zip(clips, WrappedPersonaCard.spots(clips.count)) {
            let hole = spot.applying(CGAffineTransform(scaleX: k, y: k))
            let asset = AVURLAsset(url: clip.url)   // has to stay around while its track is used
            let source = try await asset.loadTracks(withMediaType: .video)[0]
            let (all, natural, stored) = try await source.load(.timeRange, .naturalSize, .preferredTransform)
            let track = movie.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!

            // short ones start over until the time is full
            var end = CMTime.zero
            while end < length {
                let part = CMTimeRange(start: all.start, duration: min(all.duration, length - end))
                try track.insertTimeRange(part, of: source, at: end)
                end = end + part.duration
            }

            // upright, then as big as needed to fill the hole
            let upright = stored.concatenating(CGAffineTransform(rotationAngle: clip.angle))
            let box = CGRect(origin: .zero, size: natural).applying(upright)
            let fill = max(hole.width / box.width, hole.height / box.height)
            let place = upright
                .concatenating(CGAffineTransform(translationX: -box.midX, y: -box.midY))
                .concatenating(CGAffineTransform(scaleX: fill, y: fill))
                .concatenating(CGAffineTransform(translationX: hole.midX, y: hole.midY))
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
            layer.setTransform(place, at: .zero)
            layer.setCropRectangle(hole.applying(place.inverted()), at: .zero)
            layers.append(layer)
        }

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: length)
        instruction.layerInstructions = layers

        let composition = AVMutableVideoComposition()
        composition.renderSize = size
        composition.frameDuration = CMTime(value: 1, timescale: 30)
        composition.instructions = [instruction]

        let videos = try await save(movie, composition)
        let front = CIImage(cgImage: card), behind = AVURLAsset(url: videos)
        let withCard = try await AVMutableVideoComposition.videoComposition(with: behind) { request in
            request.finish(with: front.composited(over: request.sourceImage), context: nil)
        }
        let out = try await save(behind, withCard)
        try FileManager.default.removeItem(at: videos)
        return out
    }

    private static func save(_ movie: AVAsset, _ composition: AVVideoComposition) async throws -> URL {
        let export = AVAssetExportSession(asset: movie, presetName: AVAssetExportPresetHighestQuality)!
        export.videoComposition = composition
        let out = try WrappedYearVideo.newFile()
        try await export.export(to: out, as: .mp4)
        return out
    }
}
