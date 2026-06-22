import Foundation

/// One rung of the menu-bar-item activation fallback ladder.
enum BarAction: Equatable { case axPress, syntheticClick, chevronDance, giveUp }

/// Pure, testable policy for *which* activation strategy to try for a status item
/// and *how* to fall back when one fails. The side-effecting machinery (AX presses,
/// synthetic clicks, frame polling) lives in `MenuBarItemsModel.activate`; keeping the
/// decision here lets us prove the ladder without driving the window server.
enum BarActivation {
    /// First action for an item, given whether an AX element matched its frame.
    /// AX is always preferred (positionless, never moves the cursor, draws above the
    /// island, and works even for notch-suppressed items). With no AX match, a parked
    /// item needs the overflow chevron revealed first; a visible one can be clicked.
    static func firstAction(isHidden: Bool, hasAXMatch: Bool) -> BarAction {
        if hasAXMatch { return .axPress }
        return isHidden ? .chevronDance : .syntheticClick
    }

    /// Next action after a failed attempt, within the retry budget. A failed AX press
    /// degrades to a synthetic click; a failed click retries as a click (after a wake
    /// nudge in the caller); a failed dance retries the dance. Out of budget → give up.
    static func nextAction(after failed: BarAction, attempt: Int, maxAttempts: Int) -> BarAction {
        guard attempt < maxAttempts else { return .giveUp }
        switch failed {
        case .axPress:        return .syntheticClick
        case .syntheticClick: return .syntheticClick
        case .chevronDance:   return .chevronDance
        case .giveUp:         return .giveUp
        }
    }
}
