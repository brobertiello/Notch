import SwiftUI

/// The fixed Home page's own module: always enabled (never listed in Settings), owns the Today
/// card's services. Registering Home as a module gives those services the same start/stop
/// lifecycle as everything else; the page itself is laid out by `HomePage` from every enabled
/// module's Home card, with this module's card (Today) in the second slot.
@MainActor
final class HomeModule: NotchModule {
    let id = ModuleID.home
    let title = "Home"
    let icon = "house"
    let summary = "Date, weather and your next event"
    let tabSide = TabSide.none

    let weather = WeatherService()
    let calendar = CalendarService()

    func start() { calendar.start() }

    func stop() {
        calendar.stop()
        weather.stop()
    }

    /// Never shown: ExpandedPanelView renders `HomePage` for the Home tab.
    func pageView() -> AnyView { AnyView(EmptyView()) }

    func homeCard() -> AnyView? { AnyView(TodayCard(weather: weather, calendar: calendar)) }
}
