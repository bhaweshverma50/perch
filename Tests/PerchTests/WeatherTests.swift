import XCTest
@testable import Perch

final class WeatherConditionTests: XCTestCase {
    func testWMOMapping() {
        XCTAssertEqual(WeatherCondition.from(wmo: 0), .clear)
        XCTAssertEqual(WeatherCondition.from(wmo: 2), .partlyCloudy)
        XCTAssertEqual(WeatherCondition.from(wmo: 3), .cloudy)
        XCTAssertEqual(WeatherCondition.from(wmo: 48), .fog)
        XCTAssertEqual(WeatherCondition.from(wmo: 55), .drizzle)
        XCTAssertEqual(WeatherCondition.from(wmo: 65), .rain)
        XCTAssertEqual(WeatherCondition.from(wmo: 82), .rain)   // showers
        XCTAssertEqual(WeatherCondition.from(wmo: 75), .snow)
        XCTAssertEqual(WeatherCondition.from(wmo: 95), .thunder)
        XCTAssertEqual(WeatherCondition.from(wmo: 12345), .cloudy)  // unknown → cloudy
    }

    func testEffectMapping() {
        XCTAssertEqual(WeatherCondition.clear.effect(isDay: true), .sun)
        XCTAssertEqual(WeatherCondition.clear.effect(isDay: false), .clouds)  // night-clear = calm
        XCTAssertEqual(WeatherCondition.rain.effect(isDay: true), .rain)
        XCTAssertEqual(WeatherCondition.thunder.effect(isDay: true), .thunder)
        XCTAssertEqual(WeatherCondition.snow.effect(isDay: false), .snow)
    }

    func testDayNightSymbolDiffers() {
        XCTAssertNotEqual(WeatherCondition.clear.symbol(isDay: true),
                          WeatherCondition.clear.symbol(isDay: false))
    }

    func testAnimationIntensity() {
        XCTAssertEqual(WeatherAnimationLevel.off.intensity, 0)
        XCTAssertGreaterThan(WeatherAnimationLevel.lively.intensity, WeatherAnimationLevel.calm.intensity)
    }

    func testTimeOfDay() {
        XCTAssertEqual(TimeOfDay.resolve(isDay: false, hour: 12), .night, "night overrides hour")
        XCTAssertEqual(TimeOfDay.resolve(isDay: true, hour: 6), .dawn)
        XCTAssertEqual(TimeOfDay.resolve(isDay: true, hour: 12), .day)
        XCTAssertEqual(TimeOfDay.resolve(isDay: true, hour: 18), .dusk)
    }

    func testSkyPalette() {
        // Clear day shows the sun, no clouds; thunder is dark + cloudy, no sun.
        let clear = WeatherSkyPalette.make(.clear, .day)
        XCTAssertGreaterThan(clear.lightOpacity, 0)
        XCTAssertEqual(clear.cloudOpacity, 0)
        let thunder = WeatherSkyPalette.make(.thunder, .day)
        XCTAssertEqual(thunder.lightOpacity, 0)
        XCTAssertGreaterThan(thunder.cloudOpacity, 0.5)
        XCTAssertTrue(thunder.cloudDark)
        // Partly cloudy keeps the sun AND adds clouds.
        let partly = WeatherSkyPalette.make(.partlyCloudy, .day)
        XCTAssertGreaterThan(partly.lightOpacity, 0)
        XCTAssertGreaterThan(partly.cloudOpacity, 0)
    }
}
