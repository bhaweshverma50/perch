import XCTest
@testable import Islet

final class NotchGeometryTests: XCTestCase {
    let geo = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982),
                            notchWidth: 200, notchHeight: 32, isSynthetic: false)

    func testCollapsedRectHugsTopCenterWithLip() {
        let r = geo.collapsedRect
        XCTAssertEqual(r.midX, 756, accuracy: 0.5)
        XCTAssertEqual(r.maxY, 982, accuracy: 0.5)                  // top-anchored
        XCTAssertEqual(r.height, 32 + NotchGeometry.lip)            // notch + visible lip
        XCTAssertEqual(r.width, 200)
    }

    func testExpandedRectStaysTopAnchoredAndCentered() {
        let r = geo.expandedRect
        XCTAssertEqual(r.midX, 756, accuracy: 0.5)
        XCTAssertEqual(r.maxY, 982, accuracy: 0.5)
        XCTAssertEqual(r.size, NotchGeometry.expandedSize)
    }

    func testSecondaryScreenOffsetsAreRespected() {
        // Screens left of the main display have negative origins — the island must
        // still center on THAT screen, not the global origin.
        let g = NotchGeometry(screen: CGRect(x: -2000, y: 100, width: 1000, height: 800),
                              notchWidth: 220, notchHeight: 24, isSynthetic: true)
        XCTAssertEqual(g.collapsedRect.midX, -1500, accuracy: 0.5)
        XCTAssertEqual(g.collapsedRect.maxY, 900, accuracy: 0.5)
    }
}

final class PomodoroModelTests: XCTestCase {
    func testStartTickAndCompletion() {
        var fakeNow = Date(timeIntervalSince1970: 1_000)
        let m = PomodoroModel(length: 60, now: { fakeNow })

        m.start()
        XCTAssertTrue(m.isRunning)

        fakeNow = fakeNow.addingTimeInterval(45)
        m.tick()
        XCTAssertEqual(m.remaining, 15, accuracy: 0.01)
        XCTAssertEqual(m.progress, 0.75, accuracy: 0.01)

        fakeNow = fakeNow.addingTimeInterval(30)   // past the end
        m.tick()
        XCTAssertEqual(m.remaining, 0)
        XCTAssertFalse(m.isRunning, "completion stops the run")
    }

    func testPausePreservesRemainingAndResetRestoresLength() {
        var fakeNow = Date(timeIntervalSince1970: 0)
        let m = PomodoroModel(length: 120, now: { fakeNow })
        m.start()
        fakeNow = fakeNow.addingTimeInterval(20)
        m.pause()
        XCTAssertEqual(m.remaining, 100, accuracy: 0.01)
        XCTAssertFalse(m.isRunning)

        m.reset()
        XCTAssertEqual(m.remaining, 120)
        XCTAssertFalse(m.isActive)
    }

    func testClockTextFormats() {
        let m = PomodoroModel(length: 25 * 60)
        XCTAssertEqual(m.clockText, "25:00")
    }
}

@MainActor
final class ClipboardHistoryTests: XCTestCase {
    func testRecordDedupesAndCaps() {
        let h = ClipboardHistory(capacity: 3)
        h.record("a"); h.record("b"); h.record("c")
        XCTAssertEqual(h.items.map(\.text), ["c", "b", "a"])

        h.record("a")   // duplicate moves to front, no growth
        XCTAssertEqual(h.items.map(\.text), ["a", "c", "b"])

        h.record("d")   // capacity 3: oldest falls off
        XCTAssertEqual(h.items.map(\.text), ["d", "a", "c"])
    }

    func testPreviewFlattensAndTruncates() {
        let h = ClipboardHistory()
        h.record("line one\nline two")
        XCTAssertEqual(h.items.first?.preview, "line one ⏎ line two")
        h.record(String(repeating: "x", count: 200))
        XCTAssertEqual(h.items.first!.preview.count, 91)   // 90 + ellipsis
    }
}
