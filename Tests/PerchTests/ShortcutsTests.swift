import XCTest
@testable import Perch

/// `ShortcutsModel.parse` is the only logic in the Do module that doesn't touch a
/// Process — everything that can be tested without spawning `/usr/bin/shortcuts`
/// lives here. The CLI emits one shortcut name per line; parsing must survive a
/// trailing newline, CRLF line endings, blank/whitespace-only lines, and duplicate
/// names while preserving the first-seen order the grid renders in.
final class ShortcutsParseTests: XCTestCase {
    func testTrailingNewlineDropsTheEmptyTail() {
        // `shortcuts list` always ends its last line with \n — the split must not
        // produce a phantom empty capsule.
        XCTAssertEqual(ShortcutsModel.parse(listOutput: "Send Message\nStart Timer\n"),
                       ["Send Message", "Start Timer"])
    }

    func testCRLFLineEndingsAreTrimmed() {
        // Process pipes can carry \r\n; the \r must be stripped, not kept on the name.
        XCTAssertEqual(ShortcutsModel.parse(listOutput: "Lights On\r\nLights Off\r\n"),
                       ["Lights On", "Lights Off"])
    }

    func testEmptyOutputYieldsNoNames() {
        XCTAssertEqual(ShortcutsModel.parse(listOutput: ""), [])
    }

    func testDuplicateNamesAreDeduped() {
        // Two shortcuts can't share a name in practice, but a flaky CLI repeating a
        // line must not double-render a capsule.
        XCTAssertEqual(ShortcutsModel.parse(listOutput: "Run\nRun\nOther\nRun\n"),
                       ["Run", "Other"])
    }

    func testWhitespaceOnlyLinesAreDropped() {
        XCTAssertEqual(ShortcutsModel.parse(listOutput: "Alpha\n   \n\t\nBeta\n"),
                       ["Alpha", "Beta"])
    }

    func testSurroundingWhitespaceIsTrimmedPerName() {
        XCTAssertEqual(ShortcutsModel.parse(listOutput: "  Padded Name  \n\tTabbed\t\n"),
                       ["Padded Name", "Tabbed"])
    }

    func testFirstSeenOrderIsPreserved() {
        // Dedupe keeps the FIRST occurrence's position — not last-write-wins.
        XCTAssertEqual(ShortcutsModel.parse(listOutput: "C\nA\nB\nA\nC\n"),
                       ["C", "A", "B"])
    }
}

/// A ✓/✗ result drives a transient flash, so the view must only re-animate on a real
/// change — pin the Equatable contract that gates it.
final class ShortcutRunResultTests: XCTestCase {
    func testEquatableDistinguishesNameAndOutcome() {
        XCTAssertEqual(ShortcutRunResult(name: "X", ok: true),
                       ShortcutRunResult(name: "X", ok: true))
        XCTAssertNotEqual(ShortcutRunResult(name: "X", ok: true),
                          ShortcutRunResult(name: "X", ok: false))
        XCTAssertNotEqual(ShortcutRunResult(name: "X", ok: true),
                          ShortcutRunResult(name: "Y", ok: true))
    }
}
