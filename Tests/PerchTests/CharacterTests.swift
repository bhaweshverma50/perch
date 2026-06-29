import XCTest
@testable import Perch

/// The parametric character model + the pure expression resolution. Deterministic,
/// unit-tested — same house style as the rest.
final class CharacterTests: XCTestCase {

    // MARK: - faceState resolution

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

    // MARK: - colour resolution

    func testColorHexMoodOverrideWins() {
        let c = Character(id: "x", name: "X", tint: "#FFFFFF", moodTint: ["asleep": "#3A7BFF"])
        XCTAssertEqual(c.colorHex(for: .asleep), "#3A7BFF")
        XCTAssertEqual(c.colorHex(for: .happy), "#FFFFFF")
    }
    func testColorHexNilWhenUntinted() {
        let c = Character(id: "x", name: "X")
        XCTAssertNil(c.colorHex(for: .idle))
    }

    // MARK: - roster

    func testBuiltInLookupAndDistinctShapes() {
        XCTAssertEqual(Character.builtIn("perch")?.name, "Perch")
        XCTAssertNil(Character.builtIn("does-not-exist"))
        // The three built-ins must be visually distinct (no twin characters).
        let shapes = Set(Character.builtIns.map { "\($0.eyeShape)-\($0.eyeW)x\($0.eyeH)" })
        XCTAssertEqual(shapes.count, Character.builtIns.count, "built-in eyes must each look different")
    }
}
