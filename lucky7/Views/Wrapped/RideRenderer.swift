// Views/Wrapped/RideRenderer.swift
// Draws one picture of the ride: the video frame, the person's own videos and numbers in the
// empty spots, then the glow, titles and LED dots on top.

import CoreVideo
import Metal
import simd
import UIKit

/// The person's own things that go into the empty spots of the ride.
nonisolated struct RideContent {
    let hours, sessions, sign: MTLTexture
    /// One per train window and one per billboard, already matched to the shape of the spot.
    let windows, billboards: [MTLTexture]
    /// The longest session, for the big window.
    let longest: MTLTexture
}

nonisolated struct RidePicture {
    enum Background {
        case ride(frame: Int, lift: Float, bloom: Float)
        /// Light burst made of dots. The middle is in points from the top left of the 402 x 874 canvas.
        case dots(colours: [SIMD3<Float>], middle: CGPoint, strength: Float, navy: Float)
    }

    struct Title {
        let texture: MTLTexture
        /// In points on the 402 x 874 canvas.
        var rect: CGRect
        var alpha: Float
    }

    var background: Background
    /// Seconds. Drives the session videos and the moving light.
    var time: Double
    var dim: Float = 1
    var scrim: Float = 0
    var titles: [Title] = []
}

nonisolated final class RideRenderer: @unchecked Sendable {
    /// Everything in the design is placed on this canvas.
    static let canvas = CGSize(width: 402, height: 874)

    enum Failure: Error { case noMetal, missingFile(String) }

    let device: MTLDevice
    let track: RideTrack
    private let queue: MTLCommandQueue
    private let library: MTLLibrary
    private let copy, beam, paint, clip, dots, bright, blur, rays, title, final: MTLRenderPipelineState
    private let mask, zebra, panelBack: MTLTexture
    private let scene, glowA, glowB, wideA, wideB, light, words: MTLTexture
    private let low, high: [SIMD4<Float>]
    private var cache: CVMetalTextureCache!

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw Failure.noMetal }
        self.device = device
        self.queue = queue
        track = try RideTrack.load(from: Self.file("wrapped_track", "json"))
        let library = try device.makeLibrary(source: RideShaders.source, options: nil)
        self.library = library

        func pipeline(_ vertex: String, _ fragment: String, blend: Bool = false, keepsAlpha: Bool = false) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            let c = d.colorAttachments[0]!
            c.pixelFormat = .bgra8Unorm
            c.isBlendingEnabled = blend
            c.sourceRGBBlendFactor = .one
            c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            // Road paint lowers the alpha of the picture. The last step reads that to put weaker LED dots on it.
            c.sourceAlphaBlendFactor = keepsAlpha ? .one : .zero
            c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor: d)
        }
        copy = try pipeline("full", "rideCopy")
        beam = try pipeline("full", "rideBeam")
        paint = try pipeline("flatVertex", "flatFragment", blend: true)
        clip = try pipeline("flatVertex", "flatFragment", blend: true, keepsAlpha: true)
        dots = try pipeline("full", "rideDots")
        bright = try pipeline("full", "rideBright")
        blur = try pipeline("full", "rideBlur")
        rays = try pipeline("full", "rideRays")
        title = try pipeline("titleVertex", "titleFragment", blend: true, keepsAlpha: true)
        final = try pipeline("full", "rideFinal")

        func target(_ w: Int, _ h: Int) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            return device.makeTexture(descriptor: d)!
        }
        scene = target(804, 1748)
        glowA = target(201, 437)
        glowB = target(201, 437)
        wideA = target(100, 218)
        wideB = target(100, 218)
        light = target(134, 291)
        words = target(804, 1748)

        let maskImage = UIImage(contentsOfFile: try Self.file("wrapped_mask", "png").path)!.cgImage!
        mask = Self.texture([maskImage], device: device, queue: queue, array: false)
        zebra = Self.texture([RideText.zebra()], device: device, queue: queue)
        panelBack = Self.texture([RideText.plain(UIColor(red: 0.01, green: 0.03, blue: 0.2, alpha: 1))], device: device, queue: queue)
        low = track.buildings.map { SIMD4($0[0], $0[1], $0[2], 0) }
        high = track.buildings.map { SIMD4($0[3], $0[4], $0[5], 0) }
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
    }

    static func file(_ name: String, _ type: String) throws -> URL {
        guard let url = Bundle.main.url(forResource: name, withExtension: type) else { throw Failure.missingFile("\(name).\(type)") }
        return url
    }

    // MARK: - Textures

    /// All pictures must have the same size. They become the layers of one texture.
    func texture(_ pictures: [CGImage], array: Bool = true) -> MTLTexture {
        Self.texture(pictures, device: device, queue: queue, array: array)
    }

    func texture(_ buffer: CVPixelBuffer) -> MTLTexture? {
        var made: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, nil, .bgra8Unorm, CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0, &made)
        return made.flatMap(CVMetalTextureGetTexture)
    }

    private static func texture(_ pictures: [CGImage], device: MTLDevice, queue: MTLCommandQueue, array: Bool = true) -> MTLTexture {
        let w = pictures[0].width, h = pictures[0].height
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: true)
        if array {
            d.textureType = .type2DArray
            d.arrayLength = pictures.count
        }
        let t = device.makeTexture(descriptor: d)!
        for (i, picture) in pictures.enumerated() {
            // Drawn in the picture's own colour space, so the numbers stay as they were in the file.
            let own = picture.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
            let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: own ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.draw(picture, in: CGRect(x: 0, y: 0, width: w, height: h))
            t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, slice: i, withBytes: c.data!, bytesPerRow: w * 4, bytesPerImage: w * h * 4)
        }
        if t.mipmapLevelCount > 1 {
            let b = queue.makeCommandBuffer()!, e = b.makeBlitCommandEncoder()!
            e.generateMipmaps(for: t)
            e.endEncoding()
            b.commit()
        }
        return t
    }

    // MARK: - Drawing

    /// Fills the drawable like `scaledToFill`: the canvas keeps its shape and what sticks out is cut off.
    func draw(_ picture: RidePicture, video: MTLTexture?, content: RideContent?, on drawable: MTLDrawable, _ target: MTLTexture) {
        let b = queue.makeCommandBuffer()!
        let w = Double(target.width), h = Double(target.height)
        let k = max(w / Self.canvas.width, h / Self.canvas.height), cw = Self.canvas.width * k, ch = Self.canvas.height * k
        encode(picture, video: video, content: content, into: target, viewport: MTLViewport(originX: (w - cw) / 2, originY: (h - ch) / 2, width: cw, height: ch, znear: 0, zfar: 1), b)
        b.present(drawable)
        b.commit()
    }

    /// A 1080 x 1920 picture for sharing. `top` is where it starts on the canvas, in points.
    func still(_ picture: RidePicture, video: MTLTexture?, content: RideContent?, top: Double) -> CGImage {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1080, height: 1920, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        let t = device.makeTexture(descriptor: d)!, b = queue.makeCommandBuffer()!, k = 1080 / Self.canvas.width
        encode(picture, video: video, content: content, into: t, viewport: MTLViewport(originX: 0, originY: -top * k, width: 1080, height: Self.canvas.height * k, znear: 0, zfar: 1), b)
        b.commit()
        b.waitUntilCompleted()
        let c = CGContext(data: nil, width: 1080, height: 1920, bitsPerComponent: 8, bytesPerRow: 1080 * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        t.getBytes(c.data!, bytesPerRow: 1080 * 4, from: MTLRegionMake2D(0, 0, 1080, 1920), mipmapLevel: 0)
        return c.makeImage()!
    }

    private func encode(_ p: RidePicture, video: MTLTexture?, content: RideContent?, into target: MTLTexture, viewport: MTLViewport, _ b: MTLCommandBuffer) {
        var end = RideFinalUniforms(time: Float(p.time.truncatingRemainder(dividingBy: 1000)), dim: p.dim, scrim: p.scrim)

        switch p.background {
        case .ride(let frame, let lift, let bloom):
            guard let video else { return }
            let cam = track.camera(at: frame), dark = lift > 0 ? 0 : beamAmount(frame, cam)
            if dark > 0 {
                pass(b, beam, scene, [video, mask], dark)
            } else {
                pass(b, copy, scene, [video], lift)
            }
            if lift == 0, let content { drawSpots(b, frame, cam, video, content, p.time) }
            end.speed = min(max(cam.speed / 42, 0), 1)
            // less glow while the road text is up, almost none at the red light
            end.bloom = mix(bloom * (1 - 0.6 * dark), 0.07, smooth(Float(frame - 898) / 12) * (1 - smooth(Float(frame - 1062) / 34)))

        case .dots(let colours, let middle, let strength, let navy):
            let c = colours.map { SIMD4($0, 1) }
            let mid = SIMD2(Float(middle.x), Float(Self.canvas.height - middle.y))
            pass(b, dots, scene, [], RideDotsUniforms(colours: (c[0], c[1], c[2]), middle: mid, time: Float(p.time), strength: strength, navy: navy))
            end.centre = mid / SIMD2(402, 874)
            end.led = 0
            end.bloom = 0.8
        }

        pass(b, bright, glowA, [scene], Float(0))
        pass(b, blur, glowB, [glowA], SIMD2<Float>(1 / 201, 0))
        pass(b, blur, glowA, [glowB], SIMD2<Float>(0, 1 / 437))
        pass(b, blur, wideB, [glowA], SIMD2<Float>(1.6 / 100, 0))
        pass(b, blur, wideA, [wideB], SIMD2<Float>(0, 1.6 / 218))
        pass(b, rays, light, [glowA], end.centre)

        let e = encoder(b, words, clear: true)
        e.setRenderPipelineState(title)
        for t in p.titles where t.alpha > 0 {
            var u = (SIMD4(Float(t.rect.minX), Float(t.rect.minY), Float(t.rect.width), Float(t.rect.height)), SIMD4(t.alpha, 0, 0, 0))
            e.setVertexBytes(&u, length: 32, index: 0)
            e.setFragmentTexture(t.texture, index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        e.endEncoding()

        pass(b, final, target, [scene, glowA, wideA, light, mask, words], end, viewport: viewport)
    }

    private func encoder(_ b: MTLCommandBuffer, _ to: MTLTexture, clear: Bool) -> MTLRenderCommandEncoder {
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = to
        d.colorAttachments[0].loadAction = clear ? .clear : .load
        d.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        d.colorAttachments[0].storeAction = .store
        return b.makeRenderCommandEncoder(descriptor: d)!
    }

    private func pass<U>(_ b: MTLCommandBuffer, _ p: MTLRenderPipelineState, _ to: MTLTexture, _ textures: [MTLTexture], _ uniforms: U, viewport: MTLViewport? = nil) {
        let e = encoder(b, to, clear: true)
        e.setRenderPipelineState(p)
        if let viewport { e.setViewport(viewport) }
        for (i, t) in textures.enumerated() { e.setFragmentTexture(t, index: i) }
        withUnsafeBytes(of: uniforms) { e.setFragmentBytes($0.baseAddress!, length: MemoryLayout<U>.stride, index: 0) }
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    // MARK: - The empty spots

    /// The road letters lean away from you, so they read like real road paint.
    private var signs: [RideTrack.Quad] {
        [track.hoursQuad, track.sessionsQuad].map { q in q.enumerated().map { SIMD3($1.x * 1.02, $0 < 2 ? $1.y + 2.2 : $1.y, $1.z) } }
    }

    private func beamAmount(_ frame: Int, _ cam: RideTrack.Camera) -> Float {
        guard frame > 255, frame < 575 else { return 0 }
        return signs.map { q in
            let near = q[2].y - cam.position.y
            return smooth((24 - near) / 9) * smooth((near + 0.6) / 1.6)
        }.max()!
    }

    private func drawSpots(_ b: MTLCommandBuffer, _ f: Int, _ cam: RideTrack.Camera, _ video: MTLTexture, _ content: RideContent, _ time: Double) {
        let y = cam.position.y, e = encoder(b, scene, clear: false)
        e.setFragmentTexture(video, index: 1)
        e.setFragmentTexture(mask, index: 2)

        func put(_ q: RideTrack.Quad, _ t: MTLTexture, mode: Int32, slice: Int = 0, amount: Float = 1, uv: SIMD4<Float> = SIMD4(0, 0, 1, 1), behindCity: Bool = false) {
            let corners = q.map { RideCorner(clip: track.clipPosition($0, frame: f), world: SIMD4($0, 1)) }
            var u = RideWorldUniforms(eye: SIMD4(cam.position, 0), uv: uv, size: SIMD2(804, 1748), amount: amount,
                                      front: 1 - smooth(Float(f - 582) / 16), mode: mode, slice: Int32(slice), buildings: behindCity ? Int32(low.count) : 0)
            e.setRenderPipelineState(mode == 0 ? paint : clip)
            e.setVertexBytes(corners, length: MemoryLayout<RideCorner>.stride * 4, index: 0)
            e.setFragmentBytes(&u, length: MemoryLayout<RideWorldUniforms>.stride, index: 0)
            e.setFragmentBytes(low, length: MemoryLayout<SIMD4<Float>>.stride * low.count, index: 1)
            e.setFragmentBytes(high, length: MemoryLayout<SIMD4<Float>>.stride * high.count, index: 2)
            e.setFragmentTexture(t, index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        func play(_ q: RideTrack.Quad, _ t: MTLTexture, slice: Int, behindCity: Bool = false) {
            put(q, t, mode: 1, slice: slice % t.arrayLength, uv: fill(q, t), behindCity: behindCity)
        }

        if f > 300, f < 925, track.train[0].corners[0].y - y > 3 {
            for (i, spot) in track.train.enumerated() {
                let q = spot.corners.map { SIMD3($0.x + cam.trainOffset, $0.y, $0.z) }
                guard abs((q[0].x + q[2].x) / 2) < 75 else { continue }
                if i != RideTrack.bigWindow {
                    play(q, content.windows[i], slice: Int(time * 6) + i, behindCity: true)
                } else if content.longest.width > content.longest.height {
                    // Landscape doesn't fit this tall window, so it gets its own wide panel and nothing is cut off.
                    let mid = (q[0] + q[2]) / 2
                    put(panel(mid, 6.2, 5.5), panelBack, mode: 1, behindCity: true)
                    play(panel(mid, 6.2, 6.2 * Float(content.longest.height) / Float(content.longest.width)), content.longest, slice: Int(time * 8), behindCity: true)
                } else {
                    play(q, content.longest, slice: Int(time * 8), behindCity: true)
                }
            }
        }
        if f > 255, f < 575 {
            for (i, spot) in track.billboards.enumerated().sorted(by: { $0.element.corners[0].y > $1.element.corners[0].y })
            where (spot.corners[0].y + spot.corners[2].y) / 2 - y > 4 {
                play(spot.corners, content.billboards[i], slice: Int(time * 6) + i)
            }
            let crossing = 109.2 - y
            if crossing > 3, crossing < 26 {
                put([SIMD3(-4.96, 111.8, 0.008), SIMD3(4.96, 111.8, 0.008), SIMD3(4.96, 109.2, 0.008), SIMD3(-4.96, 109.2, 0.008)], zebra, mode: 0, amount: 0.42 * smooth((crossing - 3) / 7))
            }
            for (q, t) in zip(signs, [content.hours, content.sessions]) where q[2].y - y > 0.35 && q[2].y - y < 30 {
                put(q, t, mode: 0, amount: 0.96)
            }
        }
        let board = track.boardQuad, away = board[0].y - y
        if f >= 900, f < 1188, away > 1.5, away < 75 { put(board, content.sign, mode: 2, amount: smooth(Float(f - 1030) / 20)) }
        e.endEncoding()
    }

    private func panel(_ mid: SIMD3<Float>, _ w: Float, _ h: Float) -> RideTrack.Quad {
        [SIMD3(mid.x - w / 2, mid.y, mid.z + h / 2), SIMD3(mid.x + w / 2, mid.y, mid.z + h / 2),
         SIMD3(mid.x + w / 2, mid.y, mid.z - h / 2), SIMD3(mid.x - w / 2, mid.y, mid.z - h / 2)]
    }

    /// The middle part of the video that fills the spot without stretching.
    private func fill(_ q: RideTrack.Quad, _ t: MTLTexture) -> SIMD4<Float> {
        let spot = RideTrack.shape(q), own = Float(t.width) / Float(t.height)
        let w = min(1, spot / own), h = min(1, own / spot)
        return SIMD4((1 - w) / 2, (1 - h) / 2, w, h)
    }

    private func smooth(_ x: Float) -> Float { let k = min(max(x, 0), 1); return k * k * (3 - 2 * k) }
    private func mix(_ a: Float, _ b: Float, _ k: Float) -> Float { a + (b - a) * k }
}
