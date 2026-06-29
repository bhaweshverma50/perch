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

}
