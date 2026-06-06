import CoreGraphics

/// Accumulates trackpad scroll deltas into discrete swipe steps. Pure — the
/// window controller feeds it raw deltas and acts on the emitted steps.
struct SwipeAccumulator {
    private(set) var accumulated: CGFloat = 0
    let threshold: CGFloat

    init(threshold: CGFloat = 40) {
        self.threshold = threshold
    }

    /// Feed one scroll delta. Returns +1/-1 the moment the threshold is crossed
    /// (resetting for the next step), else 0.
    mutating func add(_ delta: CGFloat) -> Int {
        accumulated += delta
        if accumulated >= threshold { accumulated = 0; return 1 }
        if accumulated <= -threshold { accumulated = 0; return -1 }
        return 0
    }

    /// New gesture, clean slate — leftovers from an old swipe must not leak in.
    mutating func reset() {
        accumulated = 0
    }
}
