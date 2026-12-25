import CoreLocation
import Foundation
import Observation
import os

/// Where weather is fetched for. SPEC §4: a built-in default until a city is chosen in
/// Settings › Home.
struct WeatherLocation: Codable, Equatable, Sendable {
    var name: String
    var latitude: Double
    var longitude: Double

    /// Used until a city is chosen.
    static let fallback = WeatherLocation(name: "Cupertino", latitude: 37.323, longitude: -122.0322)

    private static let defaultsKey = "weatherLocation"

    static func saved(in defaults: UserDefaults = .standard) -> WeatherLocation {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(WeatherLocation.self, from: $0) } ?? .fallback
    }

    func save(in defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}

/// Simplified WMO weather interpretation codes (Open-Meteo `weather_code`).
enum WeatherCondition: Equatable, Sendable {
    case clear, partlyCloudy, cloudy, fog, drizzle, rain, snow, thunderstorm, unknown

    init(wmoCode: Int) {
        switch wmoCode {
        case 0: self = .clear
        case 1, 2: self = .partlyCloudy
        case 3: self = .cloudy
        case 45, 48: self = .fog
        case 51...57: self = .drizzle
        case 61...67, 80...82: self = .rain
        case 71...77, 85, 86: self = .snow
        case 95...99: self = .thunderstorm
        default: self = .unknown
        }
    }

    var label: String {
        switch self {
        case .clear: "Clear"
        case .partlyCloudy: "Partly cloudy"
        case .cloudy: "Cloudy"
        case .fog: "Fog"
        case .drizzle: "Drizzle"
        case .rain: "Rain"
        case .snow: "Snow"
        case .thunderstorm: "Thunderstorms"
        case .unknown: "—"
        }
    }

    func symbolName(isDay: Bool) -> String {
        switch self {
        case .clear: isDay ? "sun.max" : "moon.stars"
        case .partlyCloudy: isDay ? "cloud.sun" : "cloud.moon"
        case .cloudy: "cloud"
        case .fog: "cloud.fog"
        case .drizzle: "cloud.drizzle"
        case .rain: "cloud.rain"
        case .snow: "cloud.snow"
        case .thunderstorm: "cloud.bolt.rain"
        case .unknown: "thermometer.medium"
        }
    }
}

struct WeatherSnapshot: Equatable, Sendable {
    /// °F (SPEC §4).
    var temperature: Double
    var high: Double
    var low: Double
    var condition: WeatherCondition
    var isDay: Bool
    var fetchedAt: Date
}

/// Current conditions from Open-Meteo (keyless; WeatherKit needs a paid developer account).
/// No background timer: `refreshIfStale()` runs when the Home page appears, so the data is at
/// most 30 minutes old whenever it's on screen and nothing runs while it isn't.
@MainActor
@Observable
final class WeatherService {
    private(set) var snapshot: WeatherSnapshot?
    private(set) var isFailing = false
    private(set) var location: WeatherLocation

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fetch: @Sendable (URL) async throws -> Data
    @ObservationIgnored private let now: () -> Date

    static let maxAge: TimeInterval = 30 * 60
    /// After a failure, wait this long before trying again.
    static let retryDelay: TimeInterval = 5 * 60
    @ObservationIgnored private var lastAttempt: Date?
    /// Bumped whenever the running fetch stops being wanted (new city, `stop()`): a fetch only
    /// reports back while its generation is still the current one.
    @ObservationIgnored private var generation = 0

    /// `location`: nil for the one saved in `defaults`. `fetch` returns the body of a 200 response.
    init(location: WeatherLocation? = nil, defaults: UserDefaults = .standard,
         fetch: @escaping @Sendable (URL) async throws -> Data = WeatherService.download,
         now: @escaping () -> Date = Date.init) {
        self.location = location ?? .saved(in: defaults)
        self.defaults = defaults
        self.fetch = fetch
        self.now = now
    }

    nonisolated static func download(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    func refreshIfStale() {
        let date = now()
        if let snapshot, date.timeIntervalSince(snapshot.fetchedAt) < Self.maxAge { return }
        if let lastAttempt, date.timeIntervalSince(lastAttempt) < Self.retryDelay, task == nil, isFailing { return }
        guard task == nil else { return }
        lastAttempt = date
        let url = Self.requestURL(for: location)
        let fetch = fetch
        let generation = generation
        task = Task { [weak self] in
            let result: WeatherSnapshot?
            let failure: Error?
            do {
                result = try Self.decode(try await fetch(url), fetchedAt: date)
                failure = nil
            } catch {
                result = nil
                failure = error
            }
            // Superseded (the city changed, or the module stopped): this fetch's outcome belongs
            // to nothing on screen, and `task` now refers to its successor.
            guard let self, generation == self.generation else { return }
            if let failure { Logger.home.error("Weather fetch failed: \(failure.localizedDescription)") }
            task = nil
            if let result { snapshot = result }
            isFailing = result == nil
        }
    }

    func stop() {
        cancelFetch()
    }

    private func cancelFetch() {
        generation += 1
        task?.cancel()
        task = nil
    }

    /// Switches location (saved), and fetches fresh weather for it.
    func setLocation(_ newLocation: WeatherLocation) {
        location = newLocation
        newLocation.save(in: defaults)
        cancelFetch()
        snapshot = nil
        isFailing = false
        lastAttempt = nil
        refreshIfStale()
    }

    /// City name → coordinates with Apple's geocoder (no location permission needed).
    static func lookUp(_ city: String) async -> WeatherLocation? {
        guard let placemark = try? await CLGeocoder().geocodeAddressString(city).first,
              let coordinate = placemark.location?.coordinate else { return nil }
        let name = placemark.locality ?? placemark.name ?? city
        return WeatherLocation(name: name, latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    // MARK: Pure (unit-tested)

    nonisolated static func requestURL(for location: WeatherLocation) -> URL {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", location.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", location.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
            URLQueryItem(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
            URLQueryItem(name: "temperature_unit", value: "fahrenheit"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "1"),
        ]
        return components.url!
    }

    private struct Response: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double
            let weather_code: Int
            let is_day: Int
        }
        struct Daily: Decodable {
            let temperature_2m_max: [Double?]
            let temperature_2m_min: [Double?]
        }
        let current: Current
        /// Optional: without it the card still shows the current temperature.
        let daily: Daily?
    }

    nonisolated static func decode(_ data: Data, fetchedAt: Date) throws -> WeatherSnapshot {
        let response = try JSONDecoder().decode(Response.self, from: data)
        let current = response.current
        return WeatherSnapshot(
            temperature: current.temperature_2m,
            high: response.daily?.temperature_2m_max.first.flatMap(\.self) ?? current.temperature_2m,
            low: response.daily?.temperature_2m_min.first.flatMap(\.self) ?? current.temperature_2m,
            condition: WeatherCondition(wmoCode: current.weather_code),
            isDay: current.is_day != 0,
            fetchedAt: fetchedAt
        )
    }
}

extension Logger {
    static let home = Logger(subsystem: "com.brobertiello.notch", category: "home")
}
