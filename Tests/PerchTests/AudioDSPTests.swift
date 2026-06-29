import XCTest
import Accelerate
@testable import Perch

final class AudioDSPTests: XCTestCase {
    func testRMSOfSilenceIsZero() {
        XCTAssertEqual(AudioDSP.rms([Float](repeating: 0, count: 1024)), 0, accuracy: 1e-6)
    }
    func testRMSOfFullScaleSineIsRoot2Over2() {
        let n = 2048
        let s = (0..<n).map { Float(sin(2 * .pi * 440 * Double($0) / 44100)) }
        XCTAssertEqual(AudioDSP.rms(s), 0.707, accuracy: 0.02)   // RMS of unit sine ≈ 0.707
    }
    func testRMSEmptyIsZero() { XCTAssertEqual(AudioDSP.rms([]), 0) }
}
