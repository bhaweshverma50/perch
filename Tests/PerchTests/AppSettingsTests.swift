import XCTest
@testable import Perch

@MainActor
final class AppSettingsTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "perch.test.\(UUID().uuidString)")!
    }

    func testNewKeysDefaultsAndPersist() {
        let d = freshDefaults()
        let s = AppSettings(defaults: d)
        // Defaults preserve current behavior.
        XCTAssertTrue(s.idleFaceEnabled)
        XCTAssertEqual(s.mirrorShape, .circle)
        XCTAssertFalse(s.gesturesEnabled)
        XCTAssertTrue(s.batteryIndicator)
        // Mutating persists; a second instance on the same defaults reads it back.
        s.idleFaceEnabled = false
        s.mirrorShape = .square
        s.mediaControlsOrder = ["playPause", "next"]
        let s2 = AppSettings(defaults: d)
        XCTAssertFalse(s2.idleFaceEnabled)
        XCTAssertEqual(s2.mirrorShape, .square)
        XCTAssertEqual(s2.mediaControlsOrder, ["playPause", "next"])
    }

    func testAudioReactiveDefaultsOffAndRoundTrips() {
        let d = freshDefaults()
        let s = AppSettings(defaults: d)
        XCTAssertFalse(s.audioReactiveEnabled, "opt-in: defaults OFF")
        s.audioReactiveEnabled = true
        let s2 = AppSettings(defaults: d)
        XCTAssertTrue(s2.audioReactiveEnabled, "persists across loads")
    }
}
