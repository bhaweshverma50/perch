import XCTest
import CoreGraphics
@testable import Perch

/// Pure logic for the idle companion: mood drift over idle time, and the petting
/// "hover back-and-forth" detector. Same deterministic, unit-tested style as
/// `IdleFaceTests` (blinkScale / eyeOffset).
final class CompanionTests: XCTestCase {

    // MARK: - mood(idleSeconds:)

    func testMoodAlertWhenRecentlyActive() {
        XCTAssertEqual(IdleFace.mood(idleSeconds: 0), .alert)
        XCTAssertEqual(IdleFace.mood(idleSeconds: IdleFace.relaxAfter - 0.01), .alert)
    }

    func testMoodNegativeIdleIsAlert() {
        // Clock skew / first frame must never read as "asleep".
        XCTAssertEqual(IdleFace.mood(idleSeconds: -5), .alert)
    }

    func testMoodWalksRelaxedDozingAsleepAtThresholds() {
        XCTAssertEqual(IdleFace.mood(idleSeconds: IdleFace.relaxAfter), .relaxed)
        XCTAssertEqual(IdleFace.mood(idleSeconds: IdleFace.dozeAfter), .dozing)
        XCTAssertEqual(IdleFace.mood(idleSeconds: IdleFace.sleepAfter), .asleep)
        XCTAssertEqual(IdleFace.mood(idleSeconds: IdleFace.sleepAfter + 100), .asleep)
    }

    func testMoodThresholdsStrictlyIncrease() {
        XCTAssertLessThan(IdleFace.relaxAfter, IdleFace.dozeAfter)
        XCTAssertLessThan(IdleFace.dozeAfter, IdleFace.sleepAfter)
    }

    func testMoodSleepinessIsMonotonic() {
        // Sleepiness only ever increases as idle time grows — never bounces back.
        let order: [IdleFace.Mood] = [.alert, .relaxed, .dozing, .asleep]
        var lastIdx = 0
        for s in stride(from: 0.0, through: IdleFace.sleepAfter + 5, by: 0.5) {
            let idx = order.firstIndex(of: IdleFace.mood(idleSeconds: s))!
            XCTAssertGreaterThanOrEqual(idx, lastIdx, "mood regressed at idle=\(s)")
            lastIdx = idx
        }
    }

    // MARK: - dormant (idle timeline can pause)

    func testDormantOnlyWhenAsleepAndNothingGoingOn() {
        // The whole point: a deeply-idle face stops driving its 30fps timeline.
        XCTAssertTrue(IdleFace.dormant(mood: .asleep, hovering: false, playing: false,
                                       avActive: false, hasEvent: false, boop: false))
    }

    func testDormantFalseUnlessAsleep() {
        for m in [IdleFace.Mood.alert, .relaxed, .dozing] {
            XCTAssertFalse(IdleFace.dormant(mood: m, hovering: false, playing: false,
                                            avActive: false, hasEvent: false, boop: false),
                           "only .asleep is dormant; \(m) still animates")
        }
    }

    func testAnyActivityKeepsTheTimelineRunning() {
        // Each live signal independently forbids dormancy (so it resumes on any of them).
        XCTAssertFalse(IdleFace.dormant(mood: .asleep, hovering: true, playing: false, avActive: false, hasEvent: false, boop: false))
        XCTAssertFalse(IdleFace.dormant(mood: .asleep, hovering: false, playing: true, avActive: false, hasEvent: false, boop: false))
        XCTAssertFalse(IdleFace.dormant(mood: .asleep, hovering: false, playing: false, avActive: true, hasEvent: false, boop: false))
        XCTAssertFalse(IdleFace.dormant(mood: .asleep, hovering: false, playing: false, avActive: false, hasEvent: true, boop: false))
        XCTAssertFalse(IdleFace.dormant(mood: .asleep, hovering: false, playing: false, avActive: false, hasEvent: false, boop: true))
    }

    // MARK: - PetSweep (hover back-and-forth detector)

    func testPetSweepTriggersOnAlternatingSweeps() {
        var s = PetSweep()
        XCTAssertFalse(s.add(5))    // first significant sample sets direction
        XCTAssertFalse(s.add(-5))   // reversal 1
        XCTAssertFalse(s.add(5))    // reversal 2
        XCTAssertTrue(s.add(-5))    // reversal 3 → petting
    }

    func testPetSweepIgnoresSameDirection() {
        var s = PetSweep()
        for _ in 0..<10 { XCTAssertFalse(s.add(5)) }   // dragging one way is not petting
    }

    func testPetSweepIgnoresSubThresholdJitter() {
        var s = PetSweep()
        // A trembling-still cursor (tiny deltas) must not read as petting.
        for i in 0..<20 {
            let dx: CGFloat = (i % 2 == 0) ? 0.4 : -0.4
            XCTAssertFalse(s.add(dx))
        }
    }

    func testPetSweepResetsAfterTriggerSoItCanFireAgain() {
        var s = PetSweep()
        _ = s.add(5); _ = s.add(-5); _ = s.add(5)
        XCTAssertTrue(s.add(-5))    // first trigger
        // Clean slate after firing: a fresh full sweep is needed to fire again.
        XCTAssertFalse(s.add(5))
        XCTAssertFalse(s.add(-5))
        XCTAssertFalse(s.add(5))
        XCTAssertTrue(s.add(-5))
    }

    func testPetSweepResetClearsProgress() {
        var s = PetSweep()
        _ = s.add(5); _ = s.add(-5)   // partway to a trigger
        s.reset()
        XCTAssertFalse(s.add(5))
        XCTAssertFalse(s.add(-5))
        XCTAssertFalse(s.add(5))
        XCTAssertTrue(s.add(-5))
    }

    // MARK: - BoopStreak (over-tapping → irritated)

    func testBoopStreakFiresOnFastTaps() {
        var b = BoopStreak(need: 3, window: 0.6)
        XCTAssertFalse(b.tap(at: 0.0))
        XCTAssertFalse(b.tap(at: 0.2))
        XCTAssertTrue(b.tap(at: 0.4))    // 3rd fast tap → irritated
    }
    func testBoopStreakIgnoresSlowTaps() {
        var b = BoopStreak(need: 3, window: 0.6)
        XCTAssertFalse(b.tap(at: 0.0))
        XCTAssertFalse(b.tap(at: 1.0))   // gap > window → resets the streak
        XCTAssertFalse(b.tap(at: 2.0))
    }
    func testBoopStreakResetsAfterFiring() {
        var b = BoopStreak(need: 3, window: 0.6)
        _ = b.tap(at: 0.0); _ = b.tap(at: 0.2)
        XCTAssertTrue(b.tap(at: 0.4))    // first fire
        XCTAssertFalse(b.tap(at: 0.6))   // clean slate — needs a fresh streak
        XCTAssertFalse(b.tap(at: 0.8))
        XCTAssertTrue(b.tap(at: 1.0))
    }
}
