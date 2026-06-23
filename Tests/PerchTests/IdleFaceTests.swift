import XCTest
import CoreGraphics
@testable import Perch

final class IdleFaceTests: XCTestCase {

    // MARK: - blinkScale

    func testBlinkScaleOpenMostOfCycle() {
        // Mid-cycle, well away from the blink window: eyes fully open (~1.0).
        let open = IdleFace.blinkScale(at: IdleFace.blinkPeriod * 0.5)
        XCTAssertEqual(open, 1.0, accuracy: 0.05)
    }

    func testBlinkScaleDipsDuringBlink() {
        // The blink sits at the very end of each period; sample its center.
        let mid = IdleFace.blinkPeriod - IdleFace.blinkDuration / 2
        let closed = IdleFace.blinkScale(at: mid)
        XCTAssertLessThan(closed, 0.5, "eyes should squash to a thin line mid-blink")
    }

    func testBlinkScaleIsPeriodic() {
        // Same phase one period later → same scale (derived purely from phase).
        let t: TimeInterval = 0.37
        XCTAssertEqual(IdleFace.blinkScale(at: t),
                       IdleFace.blinkScale(at: t + IdleFace.blinkPeriod),
                       accuracy: 0.0001)
    }

    func testBlinkScaleNeverNegativeOrAboveOne() {
        for i in 0..<400 {
            let s = IdleFace.blinkScale(at: TimeInterval(i) * 0.02)
            XCTAssertGreaterThanOrEqual(s, 0)
            XCTAssertLessThanOrEqual(s, 1.0001)
        }
    }

    // MARK: - eyeOffset

    func testEyeOffsetCursorFarRight() {
        let off = IdleFace.eyeOffset(cursor: CGPoint(x: 5000, y: 100),
                                     center: CGPoint(x: 100, y: 100), max: 3)
        XCTAssertEqual(off.width, 3, accuracy: 0.001)   // pinned to +max on x
        XCTAssertEqual(off.height, 0, accuracy: 0.001)  // same row → no vertical glance
    }

    func testEyeOffsetCursorAtCenterIsZero() {
        let off = IdleFace.eyeOffset(cursor: CGPoint(x: 100, y: 100),
                                     center: CGPoint(x: 100, y: 100), max: 3)
        XCTAssertEqual(off.width, 0, accuracy: 0.001)
        XCTAssertEqual(off.height, 0, accuracy: 0.001)
    }

    func testEyeOffsetMagnitudeNeverExceedsMax() {
        let max: CGFloat = 3
        let center = CGPoint(x: 100, y: 100)
        // A fan of cursor directions and distances; magnitude is always clamped.
        for angle in stride(from: 0.0, to: 360.0, by: 11.0) {
            let r = angle.truncatingRemainder(dividingBy: 2) == 0 ? 0.5 : 4000.0
            let rad = angle * .pi / 180
            let cursor = CGPoint(x: center.x + CGFloat(cos(rad)) * CGFloat(r),
                                 y: center.y + CGFloat(sin(rad)) * CGFloat(r))
            let off = IdleFace.eyeOffset(cursor: cursor, center: center, max: max)
            let mag = (off.width * off.width + off.height * off.height).squareRoot()
            XCTAssertLessThanOrEqual(mag, max + 0.001, "offset must clamp to max")
        }
    }

    func testEyeOffsetCursorRightAndUp() {
        // Up on screen = -height in SwiftUI's top-left view space (we flip y).
        let off = IdleFace.eyeOffset(cursor: CGPoint(x: 200, y: 200),
                                     center: CGPoint(x: 100, y: 100), max: 3)
        XCTAssertGreaterThan(off.width, 0)
        XCTAssertLessThan(off.height, 0)
    }
}
