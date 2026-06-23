import XCTest
import SwiftUI
@testable import Perch

final class ThemeTests: XCTestCase {
    func testHexParse() {
        let c = Color.rgbComponents(hex: "#FF8A1E")
        XCTAssertNotNil(c)
        XCTAssertEqual(c!.r, 1.0, accuracy: 0.005)
        XCTAssertEqual(c!.g, 0.541, accuracy: 0.005)
        XCTAssertEqual(c!.b, 0.118, accuracy: 0.005)
        XCTAssertNotNil(Color.rgbComponents(hex: "FF8A1E"))   // no-# also ok
        XCTAssertNil(Color.rgbComponents(hex: "nope"))
        XCTAssertNil(Color.rgbComponents(hex: "#FFF"))        // wrong length
    }
}
