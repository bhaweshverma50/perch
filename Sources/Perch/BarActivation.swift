import Foundation

/// One rung of the menu-bar-item activation fallback ladder.
enum BarAction: Equatable { case syntheticClick, chevronDance, giveUp }

/// Pure, testable policy for *which* activation strategy to try for a status item
/// and *how* to fall back when one fails. The side-effecting machinery (synthetic
/// clicks, frame polling) lives in `MenuBarItemsModel.activate`; keeping the
/// decision here lets us prove the ladder without driving the window server.
enum BarActivation {
    /// First action for an item. `activate` always runs a positionless AX press inline
    /// before consulting the ladder, so this only covers the no-AX-match case: a parked
    /// item needs the overflow chevron revealed first; a visible one can be clicked.
    static func firstAction(isHidden: Bool) -> BarAction {
        return isHidden ? .chevronDance : .syntheticClick
    }

    /// Next action after a failed attempt. A synthetic click is fire-once (no success
    /// acknowledgement to retry on) and the overflow chevron is a TOGGLE — re-clicking
    /// it would close the overflow it just opened. So a failed first action gives up.
    static func nextAction(after failed: BarAction) -> BarAction {
        return .giveUp
    }
}
