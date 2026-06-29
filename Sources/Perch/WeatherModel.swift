import Foundation
import Combine
import CoreLocation
import os

private let log = Logger(subsystem: "com.perch.app", category: "Weather")

/// The animated backdrop a condition drives.
enum WeatherEffect: Equatable { case sun, clouds, rain, snow, fog, thunder }

/// A coarse weather condition, mapped from WMO weather codes. The mapping + symbol +
/// effect are pure so they're unit-testable without any network/location.
enum WeatherCondition: String, Equatable {
    case clear, partlyCloudy, cloudy, fog, drizzle, rain, snow, thunder

    /// WMO weather-interpretation code (Open-Meteo `weather_code`) → condition.
    static func from(wmo code: Int) -> WeatherCondition {
        switch code {
        case 0:               return .clear
        case 1, 2:            return .partlyCloudy
        case 3:               return .cloudy
        case 45, 48:          return .fog
        case 51, 53, 55, 56, 57: return .drizzle
        case 61, 63, 65, 66, 67, 80, 81, 82: return .rain
        case 71, 73, 75, 77, 85, 86: return .snow
        case 95, 96, 99:      return .thunder
        default:              return .cloudy
        }
    }

    /// SF Symbol for the current condition, day/night aware.
    func symbol(isDay: Bool) -> String {
        switch self {
        case .clear:        return isDay ? "sun.max.fill" : "moon.stars.fill"
        case .partlyCloudy: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case .cloudy:       return "cloud.fill"
        case .fog:          return "cloud.fog.fill"
        case .drizzle:      return "cloud.drizzle.fill"
        case .rain:         return "cloud.rain.fill"
        case .snow:         return "snowflake"
        case .thunder:      return "cloud.bolt.rain.fill"
        }
    }

    var label: String {
        switch self {
        case .clear:        return "Clear"
        case .partlyCloudy: return "Partly cloudy"
        case .cloudy:       return "Cloudy"
        case .fog:          return "Fog"
        case .drizzle:      return "Drizzle"
        case .rain:         return "Rain"
        case .snow:         return "Snow"
        case .thunder:      return "Thunderstorm"
        }
    }

    /// Precipitation heaviness 0…1 for the particle density/size (non-precip → mid).
    var precipStrength: Double {
        switch self {
        case .drizzle: return 0.3
        case .rain:    return 0.7
        case .thunder: return 0.95
        case .snow:    return 0.55
        default:       return 0.6
        }
    }

    /// The backdrop animation this condition plays.
    func effect(isDay: Bool) -> WeatherEffect {
        switch self {
        case .clear:        return isDay ? .sun : .clouds   // night-clear → calm stars/cloud drift
        case .partlyCloudy, .cloudy: return .clouds
        case .fog:          return .fog
        case .drizzle, .rain: return .rain
        case .snow:         return .snow
        case .thunder:      return .thunder
        }
    }
}

/// A resolved current-weather snapshot in the user's chosen unit.
struct WeatherNow: Equatable {
    let temperature: Double
    let high: Double?
    let low: Double?
    let condition: WeatherCondition
    let isDay: Bool
    let windKph: Double
    /// Meteorological wind direction (degrees the wind comes FROM); drives rain slant.
    let windFromDegrees: Double
    /// The next few hours for the tile's forecast strip.
    var hourly: [HourForecast] = []
}

/// One upcoming hour for the tile's forecast strip.
struct HourForecast: Equatable, Identifiable {
    let date: Date
    let temperature: Double
    let condition: WeatherCondition
    let isDay: Bool
    var id: TimeInterval { date.timeIntervalSince1970 }
}

/// Fetches current weather from Open-Meteo (free, no key, no auth — like LRCLIB) for
/// the user's location (CoreLocation when allowed, else a manually-typed city geocoded
/// via Open-Meteo). Fully fail-quiet; `IslandState` drives refresh on a timer.
@MainActor
final class WeatherModel: NSObject, ObservableObject {
    enum Status: Equatable { case idle, loading, ok, denied, error }

    @Published private(set) var current: WeatherNow?
    @Published private(set) var locationName: String = ""
    @Published private(set) var status: Status = .idle

    private let settings: AppSettings
    private let manager = CLLocationManager()
    private var refreshTask: Task<Void, Never>?
    private var locationTimeout: Task<Void, Never>?

    init(settings: AppSettings? = nil) {
        self.settings = settings ?? AppSettings.shared
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer   // weather needs no precision
    }

    /// Coalesced refresh. Picks the location path (auto vs manual) per settings.
    func scheduleRefresh() {
        guard settings.weatherEnabled else {
            refreshTask?.cancel(); locationTimeout?.cancel()
            current = nil; locationName = ""; status = .idle; return
        }
        refreshTask?.cancel()
        if current == nil { status = .loading }
        if settings.weatherLocationMode == .manual {
            refreshTask = Task { [weak self] in await self?.loadManualCity() }
        } else {
            requestAutoLocation()
        }
    }

    // MARK: - Location resolution

    private func requestAutoLocation() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()   // re-enters via the delegate
        case .authorizedAlways, .authorized, .authorizedWhenInUse:
            manager.requestLocation()
            startLocationTimeout()
        default:
            fallbackToManual()                        // denied / restricted
        }
    }

    /// CoreLocation can simply never call back (cold start, no cached fix) — without a
    /// timeout the UI sits on the loading skeleton forever. After 15s with nothing shown,
    /// fall back to the manual city (or surface "denied"). Cancelled on any real callback.
    private func startLocationTimeout() {
        locationTimeout?.cancel()
        locationTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard !Task.isCancelled, let self,
                  self.current == nil, self.status == .loading else { return }
            log.notice("Auto-location timed out after 15s — falling back")
            self.fallbackToManual()
        }
    }

    /// Denied/failed auto location → use the manual city if one's set, else surface
    /// "denied" (but never wipe an already-shown reading).
    private func fallbackToManual() {
        if !settings.weatherManualCity.isEmpty {
            log.info("Auto-location unavailable — falling back to manual city: \(self.settings.weatherManualCity)")
            refreshTask = Task { [weak self] in await self?.loadManualCity() }
        } else if current == nil {
            log.notice("No location available and no manual city set")
            status = .denied
        }
    }

    private func loadCoordinate(_ location: CLLocation) async {
        let name = await Self.reverseGeocode(location) ?? "Current Location"
        await load(lat: location.coordinate.latitude,
                   lon: location.coordinate.longitude, name: name)
    }

    private func loadManualCity() async {
        let city = settings.weatherManualCity.trimmingCharacters(in: .whitespaces)
        guard !city.isEmpty else { if current == nil { status = .error }; return }
        guard let place = await Self.geocodeCity(city) else {
            if current == nil { status = .error }; return
        }
        await load(lat: place.lat, lon: place.lon, name: place.name)
    }

    private func load(lat: Double, lon: Double, name: String) async {
        guard let now = await Self.fetch(lat: lat, lon: lon, unit: settings.weatherUnit) else {
            if current == nil { status = .error }; return
        }
        if Task.isCancelled { return }
        current = now
        locationName = name
        status = .ok
    }

    // MARK: - Networking (pure/nonisolated)

    nonisolated private static func fetch(lat: Double, lon: Double, unit: WeatherUnit) async -> WeatherNow? {
        var comps = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        comps?.queryItems = [
            .init(name: "latitude", value: String(lat)),
            .init(name: "longitude", value: String(lon)),
            .init(name: "current", value: "temperature_2m,weather_code,is_day,wind_speed_10m,wind_direction_10m"),
            .init(name: "hourly", value: "temperature_2m,weather_code,is_day"),
            .init(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
            .init(name: "temperature_unit", value: unit.apiValue),
            .init(name: "wind_speed_unit", value: "kmh"),
            .init(name: "timezone", value: "auto"),
            .init(name: "forecast_days", value: "2"),   // enough hours ahead near day's end
        ]
        guard let url = comps?.url else { return nil }
        do {
            var req = URLRequest(url: url); req.timeoutInterval = 12
            let (data, _) = try await URLSession.shared.data(for: req)
            let r = try JSONDecoder().decode(OMResponse.self, from: data)
            log.debug("Weather fetched: \(r.current.temperature_2m)° at \(lat, privacy: .public),\(lon, privacy: .public)")
            return WeatherNow(
                temperature: r.current.temperature_2m,
                high: r.daily?.temperature_2m_max.first,
                low: r.daily?.temperature_2m_min.first,
                condition: .from(wmo: r.current.weather_code),
                isDay: r.current.is_day == 1,
                windKph: r.current.wind_speed_10m,
                windFromDegrees: r.current.wind_direction_10m ?? 0,
                hourly: parseHourly(r.hourly, after: r.current.time))
        } catch {
            log.error("Weather fetch failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// The hours AFTER the current one (matched by Open-Meteo's `current.time`, so no
    /// timezone math), capped at `limit`. Local ISO strings → Dates for display.
    nonisolated private static func parseHourly(_ h: OMResponse.Hourly?, after currentTime: String,
                                                limit: Int = 5) -> [HourForecast] {
        guard let h, !h.time.isEmpty else { return [] }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd'T'HH:mm"
        let start = (h.time.firstIndex(of: currentTime) ?? -1) + 1
        var out: [HourForecast] = []
        var i = max(0, start)
        while i < h.time.count, out.count < limit {
            if let d = fmt.date(from: h.time[i]),
               i < h.temperature_2m.count, i < h.weather_code.count, i < h.is_day.count {
                out.append(HourForecast(date: d, temperature: h.temperature_2m[i],
                                        condition: .from(wmo: h.weather_code[i]), isDay: h.is_day[i] == 1))
            }
            i += 1
        }
        return out
    }

    nonisolated private static func geocodeCity(_ city: String) async -> (lat: Double, lon: Double, name: String)? {
        var comps = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        comps?.queryItems = [
            .init(name: "name", value: city),
            .init(name: "count", value: "1"),
            .init(name: "language", value: "en"),
            .init(name: "format", value: "json"),
        ]
        guard let url = comps?.url else { return nil }
        do {
            var req = URLRequest(url: url); req.timeoutInterval = 12
            let (data, _) = try await URLSession.shared.data(for: req)
            guard let first = try JSONDecoder().decode(GeoResponse.self, from: data).results?.first else {
                log.notice("Geocoding returned no results for '\(city, privacy: .public)'")
                return nil
            }
            return (first.latitude, first.longitude, first.name)
        } catch {
            log.error("Geocoding failed for '\(city, privacy: .public)': \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    nonisolated private static func reverseGeocode(_ location: CLLocation) async -> String? {
        let marks = try? await CLGeocoder().reverseGeocodeLocation(location)
        return marks?.first?.locality ?? marks?.first?.administrativeArea
    }

    private struct OMResponse: Decodable {
        struct Current: Decodable {
            let time: String
            let temperature_2m: Double
            let weather_code: Int
            let is_day: Int
            let wind_speed_10m: Double
            let wind_direction_10m: Double?
        }
        struct Hourly: Decodable {
            let time: [String]
            let temperature_2m: [Double]
            let weather_code: [Int]
            let is_day: [Int]
        }
        struct Daily: Decodable {
            let temperature_2m_max: [Double]
            let temperature_2m_min: [Double]
        }
        let current: Current
        let hourly: Hourly?
        let daily: Daily?
    }

    private struct GeoResponse: Decodable {
        struct Result: Decodable { let latitude: Double; let longitude: Double; let name: String }
        let results: [Result]?
    }
}

// CLLocationManager delivers on the main runloop (the manager is created on main), so
// the nonisolated callbacks safely hop onto the main actor.
extension WeatherModel: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            guard settings.weatherEnabled, settings.weatherLocationMode == .auto else { return }
            requestAutoLocation()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        MainActor.assumeIsolated {
            locationTimeout?.cancel()
            refreshTask = Task { [weak self] in await self?.loadCoordinate(loc) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { locationTimeout?.cancel(); fallbackToManual() }
    }
}
