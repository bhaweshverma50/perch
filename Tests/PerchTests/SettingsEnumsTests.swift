import XCTest
@testable import Perch

final class SettingsEnumsTests: XCTestCase {
    func testAllEnumsRoundTripAndLabel() {
        XCTAssertEqual(NotchHeightMode(rawValue: "matchReal"), .matchReal)
        for c in MirrorShape.allCases { XCTAssertFalse(c.label.isEmpty) }
        XCTAssertTrue(GestureSensitivity.high.threshold < GestureSensitivity.low.threshold)
    }
}
