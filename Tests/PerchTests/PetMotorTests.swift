import XCTest
import CoreGraphics
@testable import Perch

/// Pure motion + frame-stepping for the roaming pet. Deterministic, unit-tested —
/// same house style as CompanionFace / SwipeAccumulator.
final class PetMotorTests: XCTestCase {

    func testStepMovesTowardTargetCappedBySpeed() {
        // speed 100 * dt 0.05 = 5pt this tick
        XCTAssertEqual(PetMotor.step(x: 0, toward: 100, speed: 100, dt: 0.05), 5, accuracy: 0.001)
    }
    func testStepNeverOvershoots() {
        XCTAssertEqual(PetMotor.step(x: 0, toward: 3, speed: 100, dt: 0.05), 3, accuracy: 0.001)
    }
    func testStepWorksBackward() {
        XCTAssertEqual(PetMotor.step(x: 10, toward: 0, speed: 100, dt: 0.05), 5, accuracy: 0.001)
    }
    func testStepAtTargetStays() {
        XCTAssertEqual(PetMotor.step(x: 5, toward: 5, speed: 100, dt: 1), 5, accuracy: 0.001)
    }

    func testFacingLeftRightAndNeutral() {
        XCTAssertEqual(PetMotor.facing(fromDx: -3), true)   // moving left
        XCTAssertEqual(PetMotor.facing(fromDx: 3), false)   // moving right
        XCTAssertNil(PetMotor.facing(fromDx: 0))            // not moving → keep last
    }

    func testFrameIndexCyclesAndGuards() {
        XCTAssertEqual(PetMotor.frameIndex(elapsed: 0,    fps: 10, count: 4), 0)
        XCTAssertEqual(PetMotor.frameIndex(elapsed: 0.25, fps: 10, count: 4), 2)  // 2.5 → 2
        XCTAssertEqual(PetMotor.frameIndex(elapsed: 0.45, fps: 10, count: 4), 0)  // 4.5 → 4 % 4 = 0
        XCTAssertEqual(PetMotor.frameIndex(elapsed: 99,   fps: 10, count: 0), 0)  // empty anim → 0
    }
}
