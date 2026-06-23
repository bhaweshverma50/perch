import XCTest
@testable import Perch

final class OnboardingPermissionsTests: XCTestCase {
    func testAllCasesAndCopy() {
        XCTAssertEqual(OnboardingPermission.allCases.count, 5)
        for perm in OnboardingPermission.allCases {
            XCTAssertFalse(perm.title.isEmpty, "\(perm.id) has an empty title")
            XCTAssertFalse(perm.why.isEmpty, "\(perm.id) has an empty why")
        }
    }
}
