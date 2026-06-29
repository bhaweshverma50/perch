import Foundation
import CoreGraphics

/// One animation in a pet sprite sheet: which frame indices, how fast, whether it loops.
struct PetAnim: Codable, Sendable {
    var frames: [Int]
    var fps: Double
    var loop: Bool
}

/// Describes a pet sprite sheet (one horizontal row of `frameSize`-wide frames).
struct PetManifest: Codable, Sendable {
    var schema: Int
    var name: String
    var author: String?
    var license: String?
    var frameSize: Int
    var fps: Double
    var animations: [String: PetAnim]
}

/// Pure motion + frame-stepping for the roaming pet — deterministic and unit-tested,
/// same house style as `CompanionFace` / `SwipeAccumulator`. The controller feeds it
/// `dt` and random walk targets; this just does the math.
enum PetMotor {
    /// Move `x` toward `target` by at most `speed*dt`, never overshooting.
    static func step(x: CGFloat, toward target: CGFloat, speed: CGFloat, dt: Double) -> CGFloat {
        let maxMove = speed * CGFloat(dt)
        let d = target - x
        if abs(d) <= maxMove { return target }
        return x + (d > 0 ? maxMove : -maxMove)
    }

    /// Facing from horizontal velocity: true = left, false = right, nil = keep last.
    static func facing(fromDx dx: CGFloat) -> Bool? {
        if dx < -0.01 { return true }
        if dx > 0.01 { return false }
        return nil
    }

    /// Current frame index of a looping animation given elapsed seconds.
    static func frameIndex(elapsed: Double, fps: Double, count: Int) -> Int {
        guard count > 0, fps > 0 else { return 0 }
        return Int(elapsed * fps) % count
    }
}
