import XCTest
@testable import Perch

final class ClipboardCaptureTests: XCTestCase {

    // MARK: shouldRecord — reuses the password-manager concealed guard

    func testConcealedTypeIsNotRecorded() {
        let types: Set<String> = ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]
        XCTAssertFalse(ClipboardCapture.shouldRecord(types: types),
                       "a concealed (password-manager) copy must never be persisted")
    }

    func testPlainTextOnlyIsRecorded() {
        XCTAssertTrue(ClipboardCapture.shouldRecord(types: ["public.utf8-plain-text"]))
    }

    func testGuardIsSharedWithClipboardHistoryNotDuplicated() {
        // The concealed guard lives in ClipboardHistory; ClipboardCapture reuses it.
        XCTAssertEqual(ClipboardCapture.excludedTypes, ClipboardHistory.excludedTypes)
    }

    // MARK: keep — filters down to only storable representations

    func testKeepDropsUnknownTypes() {
        let mixed: Set<String> = ["public.utf8-plain-text", "public.png", "com.foo.bar"]
        XCTAssertEqual(ClipboardCapture.keep(types: mixed),
                       ["public.utf8-plain-text", "public.png"])
    }

    func testKeepReturnsEmptyWhenNothingStorable() {
        XCTAssertTrue(ClipboardCapture.keep(types: ["com.foo.bar", "com.baz.qux"]).isEmpty)
    }

    // MARK: isImage

    func testIsImageTrueForPNG() {
        XCTAssertTrue(ClipboardCapture.isImage(types: ["public.png"]))
    }

    func testIsImageTrueForTIFF() {
        XCTAssertTrue(ClipboardCapture.isImage(types: ["public.tiff"]))
    }

    func testIsImageFalseForPlainText() {
        XCTAssertFalse(ClipboardCapture.isImage(types: ["public.utf8-plain-text"]))
    }
}
