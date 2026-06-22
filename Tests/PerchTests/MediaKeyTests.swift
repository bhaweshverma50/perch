import XCTest
@testable import Perch

final class MediaKeyTests: XCTestCase {
    func testDecodeSoundKeys() {
        XCTAssertEqual(MediaKey.decode(data1: (0 << 16) | (0x0A << 8)), .soundUp)    // NX_KEYTYPE_SOUND_UP=0, keyDown
        XCTAssertEqual(MediaKey.decode(data1: (1 << 16) | (0x0A << 8)), .soundDown)  // NX_KEYTYPE_SOUND_DOWN=1
        XCTAssertEqual(MediaKey.decode(data1: (7 << 16) | (0x0A << 8)), .mute)       // NX_KEYTYPE_MUTE=7
        XCTAssertNil(MediaKey.decode(data1: (0 << 16) | (0x0B << 8)))                // keyUp (state 0xB) → ignore
        XCTAssertNil(MediaKey.decode(data1: (16 << 16) | (0x0A << 8)))               // unrelated key
    }

    func testDecodeBrightnessKeys() {
        XCTAssertEqual(MediaKey.decode(data1: (2 << 16) | (0x0A << 8)), .brightnessUp)    // NX_KEYTYPE_BRIGHTNESS_UP=2, keyDown
        XCTAssertEqual(MediaKey.decode(data1: (3 << 16) | (0x0A << 8)), .brightnessDown)  // NX_KEYTYPE_BRIGHTNESS_DOWN=3
        XCTAssertNil(MediaKey.decode(data1: (2 << 16) | (0x0B << 8)))                     // keyUp (state 0xB) → ignore
        XCTAssertNil(MediaKey.decode(data1: (3 << 16) | (0x0B << 8)))                     // keyUp → ignore
    }
}
