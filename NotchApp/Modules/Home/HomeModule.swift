import AppKit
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

    private let activityCenter: ActivityCenter?
    private let settings: SettingsStore?
    private var settingsLoop: ObservationLoop?
    private static let meetingActivityID = "home.meeting"

    /// Without an activity center (tests) there's no meeting heads-up.
    init(activityCenter: ActivityCenter? = nil, settings: SettingsStore? = nil) {
        self.activityCenter = activityCenter
        self.settings = settings
        calendar.onHeadsUpChange = { [weak self] in self?.show($0) }
    }

    func start() {
        settingsLoop = ObservationLoop(read: { [weak self] in _ = self?.settings?.meetingAlertMinutes }) { [weak self] in
            self?.applyLead()
        }
        applyLead()
        calendar.start()
    }

    func stop() {
        settingsLoop?.cancel()
        settingsLoop = nil
        calendar.stop()
        weather.stop()
    }

    private func applyLead() {
        let minutes = settings?.meetingAlertMinutes ?? 0
        calendar.headsUpLead = activityCenter != nil && minutes > 0 ? TimeInterval(minutes * 60) : nil
    }

    /// Never shown: ExpandedPanelView renders `HomePage` for the Home tab.
    func pageView() -> AnyView { AnyView(EmptyView()) }

    func homeCard() -> AnyView? { AnyView(TodayCard(weather: weather, calendar: calendar)) }

    // MARK: Meeting heads-up

    private func show(_ headsUp: Meetings.HeadsUp?) {
        guard let activityCenter else { return }
        guard let headsUp else {
            activityCenter.retract(id: Self.meetingActivityID)
            return
        }
        let event = headsUp.event
        var actions: [Notice.Action] = []
        if let link = event.link {
            actions.append(.init(label: "Join", prominent: true) { [weak self] in
                NSWorkspace.shared.open(link.url)
                self?.calendar.dismissHeadsUp()
            })
        }
        let notice = Notice(
            icon: event.link == nil ? "calendar" : "video.fill",
            tint: event.color.map { Color(red: $0.red, green: $0.green, blue: $0.blue) } ?? Theme.Colors.accent,
            title: event.title,
            value: { Meetings.countdown(to: event.start, now: $0) },
            detail: { _ in MeetingText.detail(event) },
            actions: actions,
            ticks: true
        )
        activityCenter.publish(.notice(notice, id: Self.meetingActivityID, kind: .meeting, moduleID: .home,
                                       expiresAt: headsUp.hideAt) { [weak self] in self?.calendar.dismissHeadsUp() })
    }
}

enum MeetingText {
    /// "10:30 – 11:00 · Zoom".
    static func detail(_ event: CalendarEvent) -> String {
        let times = "\(event.start.formatted(date: .omitted, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))"
        return event.link.map { "\(times) · \($0.service)" } ?? times
    }
}
