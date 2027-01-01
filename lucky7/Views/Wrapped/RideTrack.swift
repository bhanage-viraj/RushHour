import Foundation
import simd

/// Reads wrapped_track.json: where the camera and every empty spot are, for each frame of wrapped_ride.mp4.
/// World units are metres: x = right, y = forward, z = up. No UIKit needed.
nonisolated struct RideTrack: Decodable {
    /// Corners in this order: top left, top right, bottom right, bottom left.
    typealias Quad = [SIMD3<Float>]

    struct Spot: Decodable {
        /// Which sample clip the prototype shows here. Use your own clips by index instead.
        let name: String
        let corners: Quad
        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            name = try c.decode(String.self)
            corners = try c.decode([[Float]].self).map { SIMD3($0[0], $0[1], $0[2]) }
        }
    }

    struct Camera {
        let right, up, back, position: SIMD3<Float>
        /// Vertical field of view, in degrees.
        let fov: Float
        /// Add this to the x of every train window.
        let trainOffset: Float
        /// Bike speed, 0 when it stands still.
        let speed: Float
    }

    let fps: Int
    let size: [Float]
    /// First and last frame of each scene. Both are included.
    let segments: [String: [Int]]
    let billboards: [Spot]
    let train: [Spot]
    private let frames: [[Float]]
    private let hours, sessions, board: [[Float]]
    /// Boxes as x, y, z of one corner, then x, y, z of the opposite one.
    let buildings: [[Float]]

    static func load(from url: URL) throws -> RideTrack {
        try JSONDecoder().decode(RideTrack.self, from: Data(contentsOf: url))
    }

    var frameCount: Int { frames.count }
    var hoursQuad: Quad { Self.quad(hours) }
    var sessionsQuad: Quad { Self.quad(sessions) }
    /// The green sign with the number of comebacks.
    var boardQuad: Quad { Self.quad(board) }

    func camera(at frame: Int) -> Camera {
        let m = frames[min(max(frame, 0), frames.count - 1)]
        return Camera(right: SIMD3(m[0], m[4], m[8]), up: SIMD3(m[1], m[5], m[9]), back: SIMD3(m[2], m[6], m[10]),
                      position: SIMD3(m[3], m[7], m[11]), fov: m[12], trainOffset: m[13], speed: m[14])
    }

    /// The same point for a Metal vertex shader. w is the distance from the camera, so textures keep the right perspective.
    func clipPosition(_ p: SIMD3<Float>, frame: Int) -> SIMD4<Float> {
        let cam = camera(at: frame), d = p - cam.position
        let k = 1 / tan(cam.fov * .pi / 360), w = -dot(d, cam.back)
        return SIMD4(dot(d, cam.right) * k * size[1] / size[0], dot(d, cam.up) * k, w - 0.1, w)
    }

    /// The window that shows the longest session.
    static let bigWindow = 17

    /// Width divided by height.
    static func shape(_ q: Quad) -> Float { simd_length(q[1] - q[0]) / simd_length(q[0] - q[3]) }

    private static func quad(_ q: [[Float]]) -> Quad { q.map { SIMD3($0[0], $0[1], $0[2]) } }
}
