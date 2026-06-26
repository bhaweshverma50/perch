import XCTest
@testable import Perch

/// The unified Character model + the pure decisions that drive both render engines
/// (parametric shapes and text/kaomoji). Same deterministic style as the rest.
final class CharacterTests: XCTestCase {

    // MARK: - faceState resolution (shared by both engines)

    func testFaceStateBoopWinsOverEverything() {
        XCTAssertEqual(IdleFace.faceState(mood: .asleep, hovering: true, boop: true, petting: true), .boop)
    }
    func testFaceStatePetBeatsHover() {
        XCTAssertEqual(IdleFace.faceState(mood: .alert, hovering: true, boop: false, petting: true), .pet)
    }
    func testFaceStateHoverBeatsMood() {
        XCTAssertEqual(IdleFace.faceState(mood: .asleep, hovering: true, boop: false, petting: false), .happy)
    }
    func testFaceStateMoodMapsWhenIdle() {
        XCTAssertEqual(IdleFace.faceState(mood: .asleep,  hovering: false, boop: false, petting: false), .asleep)
        XCTAssertEqual(IdleFace.faceState(mood: .dozing,  hovering: false, boop: false, petting: false), .sleepy)
        XCTAssertEqual(IdleFace.faceState(mood: .relaxed, hovering: false, boop: false, petting: false), .idle)
        XCTAssertEqual(IdleFace.faceState(mood: .alert,   hovering: false, boop: false, petting: false), .idle)
    }

    // MARK: - frame(for:) — kaomoji per state, falling back to idle

    func testFrameFallsBackToIdle() {
        let c = Character(id: "x", name: "X", engine: .text, faces: ["idle": "(o o)"])
        XCTAssertEqual(c.frame(for: .happy), "(o o)")   // no happy frame → idle
        XCTAssertEqual(c.frame(for: .idle), "(o o)")
    }
    func testFrameUsesStateSpecificWhenPresent() {
        let c = Character(id: "x", name: "X", engine: .text, faces: ["idle": "(o o)", "happy": "(^ ^)"])
        XCTAssertEqual(c.frame(for: .happy), "(^ ^)")
    }
    func testFrameDefaultWhenNoFaces() {
        let c = Character(id: "x", name: "X", engine: .text)
        XCTAssertEqual(c.frame(for: .idle), "• •")      // never empty
    }

    // MARK: - colorHex(for:) — per-mood override, else base tint, else nil (white)

    func testColorHexMoodOverrideWins() {
        let c = Character(id: "x", name: "X", engine: .parametric, tint: "#FFFFFF", moodTint: ["asleep": "#3A7BFF"])
        XCTAssertEqual(c.colorHex(for: .asleep), "#3A7BFF")
        XCTAssertEqual(c.colorHex(for: .happy), "#FFFFFF")
    }
    func testColorHexNilWhenUntinted() {
        let c = Character(id: "x", name: "X", engine: .parametric)
        XCTAssertNil(c.colorHex(for: .idle))
    }

    // MARK: - built-in roster sanity

    func testBuiltInLookup() {
        XCTAssertEqual(Character.builtIn("perch")?.name, "Perch")
        XCTAssertNil(Character.builtIn("does-not-exist"))
    }
    func testEveryTextCharacterHasAnIdleFrame() {
        for c in Character.builtIns where c.engine == .text {
            XCTAssertNotEqual(c.frame(for: .idle), "• •", "\(c.id) is missing an idle kaomoji")
        }
    }
}
