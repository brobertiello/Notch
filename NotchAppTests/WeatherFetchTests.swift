import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 Today card — weather for the chosen city. Changing the city while a fetch is
/// in flight must never show the old city's weather under the new name, and `stop()` (module
/// disabled) must cancel whatever fetch is running.

private let denver = WeatherLocation(name: "Denver", latitude: 39.7392, longitude: -104.9903)
private let austin = WeatherLocation(name: "Austin", latitude: 30.2672, longitude: -97.7431)

private func forecast(_ temperature: Double) -> Data {
    Data(#"{"current":{"temperature_2m":\#(temperature),"weather_code":0,"is_day":1}}"#.utf8)
}

/// Stands in for the network: each request waits until the test releases it, then returns
/// that URL's canned forecast. It ignores cancellation on purpose, like a response that was
/// already on its way when the task was cancelled.
private actor FakeForecasts {
    private var waiting: [URL: CheckedContinuation<Void, Never>] = [:]
    private var released: Set<URL> = []
    private var responses: [URL: Data] = [:]
    private(set) var finished: Set<URL> = []

    func respond(to location: WeatherLocation, with data: Data) {
        responses[WeatherService.requestURL(for: location)] = data
    }

    func release(_ location: WeatherLocation) {
        let url = WeatherService.requestURL(for: location)
        released.insert(url)
        waiting.removeValue(forKey: url)?.resume()
    }

    func fetch(_ url: URL) async throws -> Data {
        if !released.contains(url) {
            await withCheckedContinuation { waiting[url] = $0 }
        }
        finished.insert(url)
        guard let data = responses[url] else { throw URLError(.badServerResponse) }
        return data
    }

    func hasFinished(_ location: WeatherLocation) -> Bool {
        finished.contains(WeatherService.requestURL(for: location))
    }

    func isWaiting(_ location: WeatherLocation) -> Bool {
        waiting[WeatherService.requestURL(for: location)] != nil
    }
}

private final class IsolatedDefaults: @unchecked Sendable {
    let name = "WeatherFetchTests-\(UUID().uuidString)"
    let defaults: UserDefaults

    init() { defaults = UserDefaults(suiteName: name)! }

    deinit { defaults.removePersistentDomain(forName: name) }
}

@MainActor
@Suite("WeatherService fetching")
struct WeatherFetchTests {
    private let forecasts = FakeForecasts()
    private let suite = IsolatedDefaults()

    private func makeService(at location: WeatherLocation) -> WeatherService {
        let forecasts = forecasts
        return WeatherService(location: location, defaults: suite.defaults, fetch: { try await forecasts.fetch($0) })
    }

    /// Lets tasks that are ready to run on the main actor run.
    private func settle() async {
        for _ in 0..<200 { await Task.yield() }
    }

    private func waitUntil(_ condition: () async -> Bool) async -> Bool {
        for _ in 0..<2000 {
            if await condition() { return true }
            await Task.yield()
        }
        return false
    }

    @Test("A fetch delivers the forecast for its city")
    func fetches() async {
        await forecasts.respond(to: denver, with: forecast(61))
        await forecasts.release(denver)
        let service = makeService(at: denver)

        service.refreshIfStale()

        #expect(await waitUntil { service.snapshot != nil })
        #expect(service.snapshot?.temperature == 61)
        #expect(!service.isFailing)
    }

    @Test("The old city's forecast is dropped when the city changed mid-fetch")
    func supersededFetchIsDropped() async {
        await forecasts.respond(to: denver, with: forecast(61))
        await forecasts.respond(to: austin, with: forecast(88))
        let service = makeService(at: denver)
        service.refreshIfStale()
        #expect(await waitUntil { await forecasts.isWaiting(denver) })

        service.setLocation(austin)
        await forecasts.release(denver)
        #expect(await waitUntil { await forecasts.hasFinished(denver) })
        await settle()

        #expect(service.location == austin)
        #expect(service.snapshot == nil, "Denver's forecast must not show under Austin")
        #expect(!service.isFailing, "the superseded fetch must not flash 'Weather unavailable'")

        await forecasts.release(austin)
        #expect(await waitUntil { service.snapshot != nil })
        #expect(service.snapshot?.temperature == 88)
    }

    @Test("stop() cancels the new city's fetch even after the old one finished")
    func stopCancelsTheCurrentFetch() async {
        await forecasts.respond(to: denver, with: forecast(61))
        await forecasts.respond(to: austin, with: forecast(88))
        let service = makeService(at: denver)
        service.refreshIfStale()
        #expect(await waitUntil { await forecasts.isWaiting(denver) })
        service.setLocation(austin)
        await forecasts.release(denver)
        #expect(await waitUntil { await forecasts.hasFinished(denver) })
        await settle()

        service.stop()
        await forecasts.release(austin)
        #expect(await waitUntil { await forecasts.hasFinished(austin) })
        await settle()

        #expect(service.snapshot == nil, "a stopped service must not take results")
    }

    @Test("Changing the city saves it in the injected defaults")
    func savesLocation() {
        let service = makeService(at: denver)
        service.setLocation(austin)
        service.stop()
        #expect(WeatherLocation.saved(in: suite.defaults) == austin)
    }
}
