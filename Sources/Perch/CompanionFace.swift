import Foundation
import CoreGraphics

/// Pure logic for the idle companion. Kept free of SwiftUI and deterministic so it's
/// unit-tested exactly like `IdleFace.blinkScale` — the view layer just renders what
/// these decide. See `CompanionTests`.

extension IdleFace {
    /// How sleepy the face is, derived purely from how long the cursor has sat still.
    enum Mood: Equatable { case alert, relaxed, dozing, asleep }

    // Idle thresholds (seconds). Tunable; defaults are demo-friendly — the face dozes
    // within ~20s and sleeps by ~45s of zero cursor movement, and ANY movement wakes it.
    // ponytail: plain constants; promote to a per-character field in Phase 1.
    nonisolated static let relaxAfter: TimeInterval = 6
    nonisolated static let dozeAfter: TimeInterval = 20
    nonisolated static let sleepAfter: TimeInterval = 45

    /// Mood as a pure step function of idle seconds. Monotonic: sleepiness only grows.
    /// Negative/zero (clock skew, first frame) reads as `.alert`, never asleep.
    nonisolated static func mood(idleSeconds: TimeInterval) -> Mood {
        if idleSeconds < relaxAfter { return .alert }
        if idleSeconds < dozeAfter { return .relaxed }
        if idleSeconds < sleepAfter { return .dozing }
        return .asleep
    }

    /// The face is dormant — and its 30fps `TimelineView` can pause — only when it's
    /// fully asleep AND nothing live needs animating. Any of these signals keeps it
    /// running (and so resumes it): pointer hover, music, mic/cam, an active one-shot
    /// beat, or a fresh tap. Pure → unit-tested; the view latches on it and re-checks
    /// the live signals each render so a wake is instant.
    nonisolated static func dormant(mood: Mood, hovering: Bool, playing: Bool,
                                    avActive: Bool, hasEvent: Bool, boop: Bool) -> Bool {
        mood == .asleep && !hovering && !playing && !avActive && !hasEvent && !boop
    }
}

/// Per-frame glue for the idle face: threads idle-dwell and the pet detector across
/// TimelineView ticks. Held in `@State` and mutated in place — deliberately NOT an
/// ObservableObject, so it never invalidates the view (the TimelineView already redraws
/// each tick). The DECISIONS it returns come from the pure, tested pieces above.
final class FaceMotor {
    struct Frame { let idleSeconds: TimeInterval; let petting: Bool }

    private var lastActive: TimeInterval = 0
    private var lastCursor: CGPoint = .zero
    private var started = false
    private var pet = PetSweep()
    private var petUntil: TimeInterval = -.greatestFiniteMagnitude

    /// Advance one tick. `idleSeconds` grows while the cursor sits still and resets to 0
    /// on ANY movement (so the face wakes instantly). While hovering the chin, the
    /// horizontal delta feeds `PetSweep`; a detected pet keeps `petting` true for ~1.5s.
    func advance(now: TimeInterval, cursor: CGPoint, hovering: Bool) -> Frame {
        guard started else {
            started = true
            lastActive = now
            lastCursor = cursor
            return Frame(idleSeconds: 0, petting: false)
        }
        let dx = cursor.x - lastCursor.x
        let moved = hypot(dx, cursor.y - lastCursor.y) > 0.5
        if moved { lastActive = now }
        if hovering {
            if pet.add(dx) { petUntil = now + 1.5 }
        } else {
            pet.reset()
        }
        lastCursor = cursor
        return Frame(idleSeconds: now - lastActive, petting: now < petUntil)
    }
}

/// Counts rapid taps to detect "stop poking me" spam. Fires once when `need` taps land
/// within `window` of each other, then resets — so over-tapping earns a self-limiting
/// irritated reaction instead of endless surprise. Pure, like `SwipeAccumulator`.
struct BoopStreak {
    let need: Int
    let window: TimeInterval
    private var count = 0
    private var last: TimeInterval = -.greatestFiniteMagnitude

    init(need: Int = 3, window: TimeInterval = 0.6) {
        self.need = need
        self.window = window
    }

    /// Register a tap at time `t`; returns true the moment a fast streak hits `need`.
    mutating func tap(at t: TimeInterval) -> Bool {
        count = (t - last <= window) ? count + 1 : 1
        last = t
        if count >= need { count = 0; return true }
        return false
    }
}

/// Detects the "pet me" gesture: a cursor sweeping back and forth across the chin.
/// Fed the per-tick horizontal delta (no global monitor — same data the TimelineView
/// already samples). Counts direction reversals of significant movement; fires once
/// when enough pile up, then resets. Mirrors `SwipeAccumulator`'s pure-struct style.
struct PetSweep {
    let reversalsToPet: Int
    let minMagnitude: CGFloat
    private var reversals = 0
    private var lastSign = 0          // -1 / 0 (none yet) / +1

    init(reversalsToPet: Int = 3, minMagnitude: CGFloat = 2) {
        self.reversalsToPet = reversalsToPet
        self.minMagnitude = minMagnitude
    }

    /// Feed one horizontal delta. Returns true the moment a full sweep is detected
    /// (then resets for the next one). Sub-threshold jitter is ignored entirely.
    mutating func add(_ dx: CGFloat) -> Bool {
        guard abs(dx) >= minMagnitude else { return false }
        let sign: Int = dx > 0 ? 1 : -1
        if lastSign != 0 && sign != lastSign {
            reversals += 1
            if reversals >= reversalsToPet {
                reset()
                return true
            }
        }
        lastSign = sign
        return false
    }

    /// New gesture, clean slate — leftover reversals must not leak across sessions.
    mutating func reset() {
        reversals = 0
        lastSign = 0
    }
}
