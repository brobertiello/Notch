import Foundation
import Testing
@testable import Notch

/// Spec: closed-notch notices — meeting heads-up, battery, headphones, busy apps.

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

struct MeetingTests {
    @Test func findsCallLinks() {
        #expect(Meetings.link(url: nil, location: "https://us02web.zoom.us/j/8123456789?pwd=abc", notes: nil)?.service == "Zoom")
        let meet = Meetings.link(url: nil, location: "Room 4", notes: "Join: https://meet.google.com/abc-defg-hij.")
        #expect(meet?.service == "Meet")
        #expect(meet?.url.absoluteString == "https://meet.google.com/abc-defg-hij")
        #expect(Meetings.link(url: URL(string: "https://teams.microsoft.com/l/meetup-join/19%3ameeting"), location: nil, notes: nil)?.service == "Teams")
        #expect(Meetings.link(url: URL(string: "https://example.com"), location: "Cafe", notes: "Bring notes") == nil)
    }

    private func event(_ title: String, in minutes: Double, length: Double = 30, allDay: Bool = false) -> CalendarEvent {
        CalendarEvent(title: title, start: t0.addingTimeInterval(minutes * 60), end: t0.addingTimeInterval((minutes + length) * 60),
                      isAllDay: allDay, id: title)
    }

    @Test func headsUpWindow() {
        let events = [event("Later", in: 60), event("Soon", in: 3), event("Holiday", in: -60, length: 1440, allDay: true)]
        let headsUp = Meetings.headsUp(in: events, now: t0, lead: 300, grace: 300)
        #expect(headsUp?.event.title == "Soon")
        #expect(headsUp?.showAt == t0.addingTimeInterval(-120))
        #expect(headsUp?.hideAt == t0.addingTimeInterval(480))
        // Five minutes after it started, the next one is up (not yet due).
        let later = Meetings.headsUp(in: events, now: t0.addingTimeInterval(480), lead: 300, grace: 300)
        #expect(later?.event.title == "Later")
        #expect(Meetings.headsUp(in: events, now: t0, lead: 300, grace: 300, dismissed: [events[1].key])?.event.title == "Later")
    }

    @Test func shortMeetingsHideWhenTheyEnd() {
        let quick = event("Quick", in: 0, length: 2)
        #expect(Meetings.headsUp(in: [quick], now: t0, lead: 300, grace: 300)?.hideAt == quick.end)
    }

    @Test func countdowns() {
        #expect(Meetings.countdown(to: t0.addingTimeInterval(240), now: t0) == "in 4 min")
        #expect(Meetings.countdown(to: t0.addingTimeInterval(61), now: t0) == "in 2 min")
        #expect(Meetings.countdown(to: t0.addingTimeInterval(20), now: t0) == "now")
        #expect(Meetings.countdown(to: t0, now: t0.addingTimeInterval(150)) == "2 min ago")
    }
}

struct BatteryAlertTests {
    private func reading(_ percent: Double, onBattery: Bool = true) -> BatteryReading {
        BatteryReading(percent: percent, isCharging: !onBattery, onBattery: onBattery)
    }

    @Test func pluggingInIsAnnouncedOnce() {
        #expect(BatteryAlerts.evaluate(previous: reading(50), current: reading(50, onBattery: false), warned: [20]) == ([.pluggedIn], []))
        #expect(BatteryAlerts.evaluate(previous: reading(50, onBattery: false), current: reading(51, onBattery: false), warned: []).events.isEmpty)
    }

    @Test func eachThresholdOncePerDischarge() {
        var result = BatteryAlerts.evaluate(previous: reading(21), current: reading(20), warned: [])
        #expect(result.events == [.low(20)])
        result = BatteryAlerts.evaluate(previous: reading(20), current: reading(19), warned: result.warned)
        #expect(result.events.isEmpty)
        result = BatteryAlerts.evaluate(previous: reading(11), current: reading(10), warned: result.warned)
        #expect(result.events == [.low(10)])
        // Waking at 8 %: only the lower warning.
        #expect(BatteryAlerts.evaluate(previous: nil, current: reading(8), warned: []) == ([.low(10)], [10, 20]))
    }
}

struct HogAndHeadphoneTests {
    private func usage(_ pid: Int32, _ cpu: Double) -> ProcessUsage {
        ProcessUsage(pid: pid, name: "p\(pid)", cpuPercent: cpu, residentBytes: 0, diskRate: 0)
    }

    @Test func streaksBuildAndReset() {
        var streaks = HogDetector.streaks(previous: [:], usages: [usage(1, 150), usage(2, 30)])
        #expect(streaks == [1: 1])
        streaks = HogDetector.streaks(previous: streaks, usages: [usage(1, 95), usage(2, 99)])
        #expect(streaks == [1: 2, 2: 1])
        #expect(HogDetector.streaks(previous: streaks, usages: [usage(1, 10)]).isEmpty)
    }

    @Test func headphoneText() {
        #expect(HeadphoneText.battery(left: 80, right: 78, single: nil) == "L 80% · R 78%")
        #expect(HeadphoneText.battery(left: 0, right: 0, single: 64) == "64%")
        #expect(HeadphoneText.battery(left: nil, right: nil, single: 0) == nil)
        #expect(HeadphoneText.icon(for: "Sam's AirPods Pro") == "airpodspro")
        #expect(HeadphoneText.icon(for: "WH-1000XM5") == "headphones")
    }
}
