import XCTest
import CoreGraphics
@testable import Perch

final class WaveformTests: XCTestCase {

    // MARK: - barHeight range

    func testBarHeightStaysInRange() {
        // A fan of indices × times: every sample must clamp to 0.15…1.0.
        for index in 0..<Waveform.barCount {
            for step in 0..<300 {
                let t = TimeInterval(step) * 0.017   // ~irrational stride to dodge aliasing
                let h = Waveform.barHeight(index: index, at: t)
                XCTAssertGreaterThanOrEqual(h, 0.15, "bar \(index) @ \(t) dipped below the floor")
                XCTAssertLessThanOrEqual(h, 1.0, "bar \(index) @ \(t) blew past the ceiling")
            }
        }
    }

    // MARK: - bars aren't a single block

    func testDifferentBarsDifferAtSomeTime() {
        // The whole point of an EQ is independent columns — at least one moment where
        // two indices read different heights (per-index phase isn't a no-op).
        let differ = stride(from: 0.0, through: 3.0, by: 0.05).contains { t in
            Waveform.barHeight(index: 0, at: t) != Waveform.barHeight(index: 1, at: t)
        }
        XCTAssertTrue(differ, "bars 0 and 1 never differ — they're moving in lockstep")
    }

    func testNeighbouringBarsDifferAtFixedTime() {
        // Stronger: at a single representative instant, adjacent bars shouldn't all
        // collapse onto one value.
        let t: TimeInterval = 0.73
        let heights = (0..<Waveform.barCount).map { Waveform.barHeight(index: $0, at: t) }
        XCTAssertGreaterThan(Set(heights.map { ($0 * 1000).rounded() }).count, 1,
                             "all bars identical at t=\(t) — no per-index variation")
    }

    // MARK: - determinism

    func testBarHeightIsDeterministic() {
        // Pure function: same (index, t) → same height, every call (no Date()/random).
        for index in 0..<Waveform.barCount {
            let t: TimeInterval = 1.234
            XCTAssertEqual(Waveform.barHeight(index: index, at: t),
                           Waveform.barHeight(index: index, at: t),
                           accuracy: 0.0)
        }
    }
}
