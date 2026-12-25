import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 Today card (date, weather, next event) and §4 — weather location Cupertino, CA
/// by default, configurable; units °F. Data comes from Open-Meteo's keyless forecast API.

// MARK: - Helpers

private let fetchedAt = Date(timeIntervalSinceReferenceDate: 815_000_000)

/// An Open-Meteo `/v1/forecast` response in its documented shape.
private func openMeteoJSON(
    temperature: String = "64.2",
    weatherCode: Int = 0,
    isDay: Int = 1,
    dailyMax: String = "[71.3]",
    dailyMin: String = "[48.1]"
) -> Data {
    Data("""
    {
      "latitude": 37.32,
      "longitude": -122.03,
      "generationtime_ms": 0.0429153442382812,
      "utc_offset_seconds": -28800,
      "timezone": "America/Los_Angeles",
      "timezone_abbreviation": "GMT-8",
      "elevation": 354.0,
      "current_units": {
        "time": "iso8601",
        "interval": "seconds",
        "temperature_2m": "°F",
        "weather_code": "wmo code",
        "is_day": ""
      },
      "current": {
        "time": "2026-10-27T14:45",
        "interval": 900,
        "temperature_2m": \(temperature),
        "weather_code": \(weatherCode),
        "is_day": \(isDay)
      },
      "daily_units": {
        "time": "iso8601",
        "temperature_2m_max": "°F",
        "temperature_2m_min": "°F"
      },
      "daily": {
        "time": ["2026-10-27"],
        "temperature_2m_max": \(dailyMax),
        "temperature_2m_min": \(dailyMin)
      }
    }
    """.utf8)
}

/// A UserDefaults suite of its own, wiped on deinit.
private final class IsolatedDefaults: @unchecked Sendable {
    let name = "WeatherServiceTests-\(UUID().uuidString)"
    let defaults: UserDefaults

    init() { defaults = UserDefaults(suiteName: name)! }

    deinit { defaults.removePersistentDomain(forName: name) }
}

// MARK: - Location

@Suite("WeatherLocation")
struct WeatherLocationTests {
    @Test("Default is Cupertino, CA")
    func fallback() {
        let fallback = WeatherLocation.fallback
        #expect(fallback.name == "Cupertino")
        #expect(abs(fallback.latitude - 37.323) < 0.001)
        #expect(abs(fallback.longitude - -122.0322) < 0.001)
    }

    @Test("Nothing saved → the default")
    func absentFallsBackToDefault() {
        let suite = IsolatedDefaults()
        #expect(WeatherLocation.saved(in: suite.defaults) == .fallback)
    }

    @Test("A saved location is decoded")
    func savedIsDecoded() throws {
        let suite = IsolatedDefaults()
        let denver = WeatherLocation(name: "Denver", latitude: 39.7392, longitude: -104.9903)
        suite.defaults.set(try JSONEncoder().encode(denver), forKey: "weatherLocation")
        #expect(WeatherLocation.saved(in: suite.defaults) == denver)
    }

    @Test("Garbage under the key → the default")
    func garbageFallsBackToDefault() {
        let suite = IsolatedDefaults()
        suite.defaults.set(Data("not json".utf8), forKey: "weatherLocation")
        #expect(WeatherLocation.saved(in: suite.defaults) == .fallback)
    }

    @Test("Wrong type under the key → the default")
    func wrongTypeFallsBackToDefault() {
        let suite = IsolatedDefaults()
        suite.defaults.set("Cupertino", forKey: "weatherLocation")
        #expect(WeatherLocation.saved(in: suite.defaults) == .fallback)
    }
}

// MARK: - Condition

@Suite("WeatherCondition")
struct WeatherConditionTests {
    @Test("WMO code mapping", arguments: [
        (0, WeatherCondition.clear),
        (1, .partlyCloudy), (2, .partlyCloudy),
        (3, .cloudy),
        (45, .fog), (48, .fog),
        (51, .drizzle), (53, .drizzle), (55, .drizzle), (56, .drizzle), (57, .drizzle),
        (61, .rain), (63, .rain), (65, .rain), (66, .rain), (67, .rain),
        (80, .rain), (81, .rain), (82, .rain),
        (71, .snow), (73, .snow), (75, .snow), (77, .snow), (85, .snow), (86, .snow),
        (95, .thunderstorm), (96, .thunderstorm), (99, .thunderstorm),
    ])
    func mapping(code: Int, expected: WeatherCondition) {
        #expect(WeatherCondition(wmoCode: code) == expected)
    }

    @Test("Codes outside the WMO table are unknown", arguments: [-1, 4, 10, 44, 50, 58, 60, 70, 78, 84, 87, 94, 100])
    func unknownCodes(code: Int) {
        #expect(WeatherCondition(wmoCode: code) == .unknown)
    }

    @Test("Labels", arguments: [
        (WeatherCondition.clear, "Clear"),
        (.partlyCloudy, "Partly cloudy"),
        (.cloudy, "Cloudy"),
        (.fog, "Fog"),
        (.drizzle, "Drizzle"),
        (.rain, "Rain"),
        (.snow, "Snow"),
        (.thunderstorm, "Thunderstorms"),
        (.unknown, "—"),
    ])
    func labels(condition: WeatherCondition, label: String) {
        #expect(condition.label == label)
    }

    @Test("Clear and partly cloudy have day/night symbols")
    func dayNightSymbols() {
        #expect(WeatherCondition.clear.symbolName(isDay: true) == "sun.max")
        #expect(WeatherCondition.clear.symbolName(isDay: false) == "moon.stars")
        #expect(WeatherCondition.partlyCloudy.symbolName(isDay: true) == "cloud.sun")
        #expect(WeatherCondition.partlyCloudy.symbolName(isDay: false) == "cloud.moon")
    }

    @Test("Other conditions use the same symbol day and night", arguments: [
        (WeatherCondition.cloudy, "cloud"),
        (.fog, "cloud.fog"),
        (.drizzle, "cloud.drizzle"),
        (.rain, "cloud.rain"),
        (.snow, "cloud.snow"),
        (.thunderstorm, "cloud.bolt.rain"),
        (.unknown, "thermometer.medium"),
    ])
    func dayIndependentSymbols(condition: WeatherCondition, symbol: String) {
        #expect(condition.symbolName(isDay: true) == symbol)
        #expect(condition.symbolName(isDay: false) == symbol)
    }
}

// MARK: - Request

@Suite("WeatherService.requestURL")
struct WeatherRequestTests {
    static func query(_ url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
    }

    @Test("Open-Meteo forecast endpoint over HTTPS")
    func endpoint() {
        let url = WeatherService.requestURL(for: .fallback)
        #expect(url.scheme == "https")
        #expect(url.host == "api.open-meteo.com")
        #expect(url.path == "/v1/forecast")
    }

    @Test("Query for the default: current + daily max/min, °F, local timezone, one day")
    func defaultQuery() {
        let query = Self.query(WeatherService.requestURL(for: .fallback))
        #expect(query == [
            "latitude": "37.3230",
            "longitude": "-122.0322",
            "current": "temperature_2m,weather_code,is_day",
            "daily": "temperature_2m_max,temperature_2m_min",
            "temperature_unit": "fahrenheit",
            "timezone": "auto",
            "forecast_days": "1",
        ])
    }

    @Test("Coordinates are rounded to 4 decimals")
    func coordinatesRounded() {
        let location = WeatherLocation(name: "Somewhere", latitude: 51.123456, longitude: -0.1)
        let query = Self.query(WeatherService.requestURL(for: location))
        #expect(query["latitude"] == "51.1235")
        #expect(query["longitude"] == "-0.1000")
    }
}

// MARK: - Decode

@Suite("WeatherService.decode")
struct WeatherDecodeTests {
    @Test("Decodes a realistic Open-Meteo response")
    func realisticResponse() throws {
        let snapshot = try WeatherService.decode(openMeteoJSON(), fetchedAt: fetchedAt)
        #expect(snapshot == WeatherSnapshot(
            temperature: 64.2,
            high: 71.3,
            low: 48.1,
            condition: .clear,
            isDay: true,
            fetchedAt: fetchedAt
        ))
    }

    @Test("Night and weather code are carried through")
    func nightAndCode() throws {
        let snapshot = try WeatherService.decode(openMeteoJSON(weatherCode: 61, isDay: 0), fetchedAt: fetchedAt)
        #expect(snapshot.condition == .rain)
        #expect(snapshot.isDay == false)
        #expect(snapshot.condition.symbolName(isDay: snapshot.isDay) == "cloud.rain")
    }

    @Test("Integer temperatures decode as Double")
    func integerTemperatures() throws {
        let snapshot = try WeatherService.decode(openMeteoJSON(temperature: "64", dailyMax: "[71]", dailyMin: "[48]"), fetchedAt: fetchedAt)
        #expect(snapshot.temperature == 64)
        #expect(snapshot.high == 71)
        #expect(snapshot.low == 48)
    }

    @Test("Null daily values fall back to the current temperature")
    func nullDailyFallsBack() throws {
        let snapshot = try WeatherService.decode(openMeteoJSON(dailyMax: "[null]", dailyMin: "[null]"), fetchedAt: fetchedAt)
        #expect(snapshot.high == 64.2)
        #expect(snapshot.low == 64.2)
    }

    @Test("Empty daily arrays fall back to the current temperature")
    func emptyDailyFallsBack() throws {
        let snapshot = try WeatherService.decode(openMeteoJSON(dailyMax: "[]", dailyMin: "[]"), fetchedAt: fetchedAt)
        #expect(snapshot.high == 64.2)
        #expect(snapshot.low == 64.2)
    }

    @Test("Only the missing side falls back")
    func oneSideFallsBack() throws {
        let snapshot = try WeatherService.decode(openMeteoJSON(dailyMax: "[71.3]", dailyMin: "[null]"), fetchedAt: fetchedAt)
        #expect(snapshot.high == 71.3)
        #expect(snapshot.low == 64.2)
    }

    @Test("The first day is used when several are returned")
    func firstDayUsed() throws {
        let snapshot = try WeatherService.decode(openMeteoJSON(dailyMax: "[71.3, 80.0]", dailyMin: "[48.1, 50.0]"), fetchedAt: fetchedAt)
        #expect(snapshot.high == 71.3)
        #expect(snapshot.low == 48.1)
    }

    @Test("Malformed or incomplete JSON throws", arguments: [
        "",
        "not json",
        "{",
        "[]",
        #"{"current": {"temperature_2m": 64.2}}"#,
        #"{"current": {"temperature_2m": "warm", "weather_code": 0, "is_day": 1}, "daily": {"temperature_2m_max": [1], "temperature_2m_min": [1]}}"#,
        #"{"error": true, "reason": "Latitude must be in range of -90 to 90°. Given: 135.0."}"#,
    ])
    func malformedThrows(json: String) {
        #expect(throws: (any Error).self) {
            try WeatherService.decode(Data(json.utf8), fetchedAt: fetchedAt)
        }
    }
}

@Suite("WeatherService.decode without daily")
struct WeatherDecodeWithoutDailyTests {
    @Test("A response without a daily block falls back to the current temperature")
    func missingDaily() throws {
        let json = #"{"current":{"temperature_2m":64.2,"weather_code":0,"is_day":1}}"#
        let snapshot = try WeatherService.decode(Data(json.utf8), fetchedAt: Date(timeIntervalSince1970: 0))
        #expect(snapshot.high == 64.2)
        #expect(snapshot.low == 64.2)
        #expect(snapshot.condition == .clear)
    }
}
