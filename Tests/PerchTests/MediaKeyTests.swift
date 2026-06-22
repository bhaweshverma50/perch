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
}
