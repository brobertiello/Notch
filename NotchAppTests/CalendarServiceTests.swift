import EventKit
import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 Today card — date, weather and the next calendar event today: the one in
/// progress or the next to start; all-day events only when no timed event is left.

// MARK: - Helpers

private let now = Date(timeIntervalSinceReferenceDate: 815_000_000)
private let minute: TimeInterval = 60
private let hour: TimeInterval = 3_600

private func event(_ title: String, start: TimeInterval, end: TimeInterval, allDay: Bool = false) -> CalendarEvent {
    CalendarEvent(
        title: title,
        start: now.addingTimeInterval(start),
        end: now.addingTimeInterval(end),
        isAllDay: allDay,
        color: nil
    )
}

private func allDay(_ title: String) -> CalendarEvent {
    event(title, start: -10 * hour, end: 14 * hour, allDay: true)
}

// MARK: - Next event

@Suite("CalendarService.nextEvent")
struct CalendarNextEventTests {
    @Test("No events → nil")
    func empty() {
        #expect(CalendarService.nextEvent(in: [], now: now) == nil)
    }

    @Test("The next upcoming timed event, regardless of input order")
    func nextUpcoming() {
        let later = event("Later", start: 3 * hour, end: 4 * hour)
        let soon = event("Soon", start: 30 * minute, end: hour)
        let afterThat = event("After", start: 2 * hour, end: 3 * hour)
        #expect(CalendarService.nextEvent(in: [later, soon, afterThat], now: now) == soon)
    }

    @Test("An event in progress wins over one starting later")
    func inProgressWins() {
        let inProgress = event("Standup", start: -10 * minute, end: 5 * minute)
        let upcoming = event("1:1", start: 10 * minute, end: 40 * minute)
        #expect(CalendarService.nextEvent(in: [upcoming, inProgress], now: now) == inProgress)
    }

    @Test("Of two events in progress, the one that started first")
    func earliestInProgress() {
        let long = event("Workshop", start: -2 * hour, end: 2 * hour)
        let short = event("Call", start: -5 * minute, end: 10 * minute)
        #expect(CalendarService.nextEvent(in: [short, long], now: now) == long)
    }

    @Test("Ended events are skipped")
    func endedExcluded() {
        let ended = event("Breakfast", start: -2 * hour, end: -hour)
        let next = event("Lunch", start: 2 * hour, end: 3 * hour)
        #expect(CalendarService.nextEvent(in: [ended, next], now: now) == next)
    }

    @Test("Only ended events → nil")
    func onlyEnded() {
        let ended = event("Breakfast", start: -2 * hour, end: -hour)
        #expect(CalendarService.nextEvent(in: [ended], now: now) == nil)
    }

    @Test("An event ending exactly now counts as ended")
    func endingNowIsEnded() {
        let endingNow = event("Standup", start: -15 * minute, end: 0)
        let next = event("Review", start: hour, end: 2 * hour)
        #expect(CalendarService.nextEvent(in: [endingNow, next], now: now) == next)
        #expect(CalendarService.nextEvent(in: [endingNow], now: now) == nil)
    }

    @Test("An event ending a second from now is still in progress")
    func endingJustAfterNow() {
        let almostDone = event("Standup", start: -15 * minute, end: 1)
        let next = event("Review", start: hour, end: 2 * hour)
        #expect(CalendarService.nextEvent(in: [next, almostDone], now: now) == almostDone)
    }

    @Test("An event starting exactly now is current")
    func startingNow() {
        let startingNow = event("Planning", start: 0, end: hour)
        let later = event("Review", start: hour, end: 2 * hour)
        #expect(CalendarService.nextEvent(in: [later, startingNow], now: now) == startingNow)
    }

    @Test("Same start → ordered by title, regardless of input order")
    func tieBrokenByTitle() {
        let b = event("Beta sync", start: hour, end: 2 * hour)
        let a = event("Alpha sync", start: hour, end: 90 * minute)
        #expect(CalendarService.nextEvent(in: [b, a], now: now) == a)
        #expect(CalendarService.nextEvent(in: [a, b], now: now) == a)
    }

    @Test("A timed event wins over an all-day event")
    func timedBeatsAllDay() {
        let holiday = allDay("Halloween prep")
        let timed = event("Dentist", start: 5 * hour, end: 6 * hour)
        #expect(CalendarService.nextEvent(in: [holiday, timed], now: now) == timed)
    }

    @Test("All-day event when no timed event remains")
    func allDayWhenNoTimedLeft() {
        let holiday = allDay("Birthday")
        let ended = event("Breakfast", start: -3 * hour, end: -2 * hour)
        #expect(CalendarService.nextEvent(in: [ended, holiday], now: now) == holiday)
    }

    @Test("Several all-day events → ordered by start, then title")
    func allDayTieBreak() {
        let b = allDay("Birthday")
        let a = allDay("Anniversary")
        #expect(CalendarService.nextEvent(in: [b, a], now: now) == a)
    }

    @Test("An all-day event that has ended is skipped")
    func endedAllDayExcluded() {
        let yesterday = event("Yesterday", start: -30 * hour, end: -6 * hour, allDay: true)
        #expect(CalendarService.nextEvent(in: [yesterday], now: now) == nil)
    }

    @Test("Title, times, all-day flag and color are returned unchanged")
    func eventUnchanged() {
        let colored = CalendarEvent(
            title: "Design review",
            start: now.addingTimeInterval(hour),
            end: now.addingTimeInterval(2 * hour),
            isAllDay: false,
            color: .init(red: 0.35, green: 0.66, blue: 1)
        )
        #expect(CalendarService.nextEvent(in: [colored], now: now) == colored)
    }
}

// MARK: - Access

@Suite("CalendarService.access")
struct CalendarAccessTests {
    @Test("Authorization status mapping", arguments: [
        (EKAuthorizationStatus.notDetermined, CalendarService.Access.notDetermined),
        (.fullAccess, .granted),
        (.writeOnly, .denied),
        (.denied, .denied),
        (.restricted, .denied),
    ])
    func mapping(status: EKAuthorizationStatus, expected: CalendarService.Access) {
        #expect(CalendarService.access(for: status) == expected)
    }

    @Test("The legacy `authorized` raw value (same as fullAccess) is granted")
    func legacyAuthorized() throws {
        // `.authorized` is deprecated on macOS 14 and shares fullAccess's raw value (3).
        let legacy = try #require(EKAuthorizationStatus(rawValue: 3))
        #expect(CalendarService.access(for: legacy) == .granted)
    }
}
