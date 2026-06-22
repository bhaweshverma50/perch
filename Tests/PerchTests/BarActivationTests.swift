import XCTest
@testable import Perch

final class BarActivationTests: XCTestCase {
    // MARK: firstAction

    func testHiddenDances() {
        XCTAssertEqual(BarActivation.firstAction(isHidden: true), .chevronDance)
    }

    func testVisibleClicks() {
        XCTAssertEqual(BarActivation.firstAction(isHidden: false), .syntheticClick)
    }

    // MARK: nextAction

    func testFailedSyntheticClickGivesUp() {
        XCTAssertEqual(BarActivation.nextAction(after: .syntheticClick), .giveUp,
                       "a synthetic click is fire-once — no acknowledgement to retry on")
    }

    func testFailedChevronDanceGivesUp() {
        XCTAssertEqual(BarActivation.nextAction(after: .chevronDance), .giveUp,
                       "the overflow chevron is a toggle — re-clicking would close it")
    }

    func testGiveUpStaysGivenUp() {
        XCTAssertEqual(BarActivation.nextAction(after: .giveUp), .giveUp)
    }
}
