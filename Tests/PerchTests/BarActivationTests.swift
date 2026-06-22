import XCTest
@testable import Perch

final class BarActivationTests: XCTestCase {
    // MARK: firstAction

    func testAXMatchAlwaysPressesRegardlessOfHidden() {
        XCTAssertEqual(BarActivation.firstAction(isHidden: false, hasAXMatch: true), .axPress)
        XCTAssertEqual(BarActivation.firstAction(isHidden: true, hasAXMatch: true), .axPress,
                       "an AX match is the preferred path even for a parked item")
    }

    func testHiddenWithoutAXMatchDances() {
        XCTAssertEqual(BarActivation.firstAction(isHidden: true, hasAXMatch: false), .chevronDance)
    }

    func testVisibleWithoutAXMatchClicks() {
        XCTAssertEqual(BarActivation.firstAction(isHidden: false, hasAXMatch: false), .syntheticClick)
    }

    // MARK: nextAction

    func testFailedAXFallsBackToSyntheticClick() {
        XCTAssertEqual(BarActivation.nextAction(after: .axPress, attempt: 1, maxAttempts: 3), .syntheticClick)
    }

    func testFailedSyntheticClickRetriesAsSyntheticClick() {
        XCTAssertEqual(BarActivation.nextAction(after: .syntheticClick, attempt: 1, maxAttempts: 3), .syntheticClick)
    }

    func testFailedChevronDanceRetriesAsChevronDance() {
        XCTAssertEqual(BarActivation.nextAction(after: .chevronDance, attempt: 1, maxAttempts: 3), .chevronDance)
    }

    func testBudgetExhaustionGivesUp() {
        XCTAssertEqual(BarActivation.nextAction(after: .syntheticClick, attempt: 3, maxAttempts: 3), .giveUp,
                       "attempt >= maxAttempts must stop retrying")
        XCTAssertEqual(BarActivation.nextAction(after: .axPress, attempt: 5, maxAttempts: 3), .giveUp)
    }

    func testGiveUpStaysGivenUp() {
        XCTAssertEqual(BarActivation.nextAction(after: .giveUp, attempt: 1, maxAttempts: 3), .giveUp)
    }
}
