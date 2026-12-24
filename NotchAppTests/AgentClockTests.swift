import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 Agents — the timeline and the activity list show wall-clock times. They
/// read as the user's own clock does ("3:15" on a 12-hour clock, "15:15" on a 24-hour one;
/// never "03:15" in the afternoon), and the timeline's ticks sit on whole minutes so no minute
/// is skipped or shown twice.
@MainActor
@Suite("Agent clock times")
struct AgentClockTests {
    private let utc = TimeZone(identifier: "UTC")!

    private func date(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: hour, minute: minute, second: second))!
    }

    // MARK: - Clock text

    @Test("A 12-hour clock shows the hour as spoken, without AM/PM or a leading zero")
    func twelveHour() {
        let us = Locale(identifier: "en_US")
        #expect(AgentText.clock(date(15, 15), locale: us, timeZone: utc) == "3:15")
        #expect(AgentText.clock(date(9, 5), locale: us, timeZone: utc) == "9:05")
        #expect(AgentText.clock(date(0, 30), locale: us, timeZone: utc) == "12:30")
    }

    @Test("A 24-hour clock shows 24-hour time")
    func twentyFourHour() {
        let gb = Locale(identifier: "en_GB")
        #expect(AgentText.clock(date(15, 15), locale: gb, timeZone: utc) == "15:15")
        #expect(AgentText.clock(date(9, 5), locale: gb, timeZone: utc) == "09:05")
    }

    // MARK: - Timeline ticks

    private func ticks(from start: Date, minutes: Double) -> [Date] {
        AgentTimeline(start: start, end: start.addingTimeInterval(minutes * 60), lanes: []).ticks
    }

    @Test("A five-minute window ticks every whole minute inside it")
    func fiveMinutes() {
        #expect(ticks(from: date(15, 3, 20), minutes: 5) == [date(15, 4), date(15, 5), date(15, 6), date(15, 7), date(15, 8)])
    }

    @Test("A half-hour window ticks every five minutes, on the clock's fives")
    func halfHour() {
        #expect(ticks(from: date(15, 3, 20), minutes: 30) == [date(15, 5), date(15, 10), date(15, 15), date(15, 20), date(15, 25), date(15, 30)])
    }

    @Test("A ten-minute window ticks every two minutes")
    func tenMinutes() {
        #expect(ticks(from: date(15, 0), minutes: 10) == [date(15, 0), date(15, 2), date(15, 4), date(15, 6), date(15, 8), date(15, 10)])
    }

    @Test("An empty window has no ticks")
    func emptyWindow() {
        #expect(ticks(from: date(15, 0, 10), minutes: 0).isEmpty)
    }
}
