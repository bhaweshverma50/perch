import XCTest
@testable import Perch

final class VolumeMathTests: XCTestCase {
    func testStep() {
        XCTAssertEqual(VolumeMath.stepped(0.5, .up),   0.5625, accuracy: 0.0001)  // +1/16
        XCTAssertEqual(VolumeMath.stepped(0.5, .down),  0.4375, accuracy: 0.0001)
        XCTAssertEqual(VolumeMath.stepped(1.0, .up),    1.0)                       // clamp high
        XCTAssertEqual(VolumeMath.stepped(0.0, .down),  0.0)                       // clamp low
    }
}
