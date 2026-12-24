import CoreGraphics
import Foundation
import Testing
@testable import Notch

/// Spec: the UI polish — the Media page's compact/large layouts and Recently played, the System
/// tab's arithmetic and temperature groups, timers, keyboard focus, Agents grouping and tail.

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

// MARK: - Media

struct MediaLayoutTests {
    private let page = CGSize(width: 800, height: 430)

    @Test func compactLinesUpWithTheArt() {
        let layout = MediaLayout.compact(in: page)
        #expect(layout.progress.maxY == layout.art.maxY)
        #expect(layout.controls.maxY == layout.art.maxY)
        // The controls end where the bar ends, right of the title.
        #expect(layout.transport.maxX == layout.progress.maxX)
        #expect(layout.title.maxX <= layout.transport.minX)
        // The waveform and the output row share the right column, the waveform centered in it.
        #expect(abs(layout.wave.midX - layout.controls.midX) < 0.5)
        #expect(layout.wave.width < layout.controls.width)
        #expect(layout.card1.maxY < layout.card2.minY)
        #expect(layout.card2.maxY == page.height)
    }

    @Test func largeGivesTheArtItsOwnCard() {
        let layout = MediaLayout.large(in: page)
        #expect(layout.art.width == layout.card1.width - MediaLayout.pad * 2)
        #expect(abs(layout.art.midY - layout.card1.midY) < 0.5)
        #expect(layout.card2.minX > layout.card1.maxX)
        #expect(layout.title.minX >= layout.card2.minX)
        // The list sits midway between the waveform and the output row.
        let above = layout.recentList.minY - layout.wave.maxY
        let below = layout.controls.minY - layout.recentList.maxY
        #expect(abs(above - below) < 0.5)
    }

    @Test func everythingStaysOnThePage() {
        for layout in [MediaLayout.compact(in: page), MediaLayout.large(in: page)] {
            for frame in [layout.card1, layout.card2, layout.art, layout.title, layout.transport, layout.progress, layout.wave, layout.controls] {
                #expect(frame.minX >= 0 && frame.maxX <= page.width && frame.minY >= 0 && frame.maxY <= page.height, "\(frame)")
            }
        }
    }
}

@MainActor
struct MediaHistoryTests {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MediaHistory-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func track(_ title: String) -> NowPlaying {
        NowPlaying(bundleID: MediaSourceKind.spotifyBundleID, title: title, artist: "Artist", isPlaying: true)
    }

    @Test func newestFirstOneEntryPerTrackAndKept() throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let history = MediaHistory(directory: dir)
        history.record(track("A"), at: t0)
        history.record(track("B"), at: t0.addingTimeInterval(60))
        history.record(track("A"), at: t0.addingTimeInterval(120))
        #expect(history.tracks.map(\.title) == ["A", "B"])
        #expect(history.recent(excluding: track("A").trackKey).map(\.title) == ["B"])
        #expect(MediaHistory(directory: dir).tracks.map(\.title) == ["A", "B"])
    }

    @Test func blankTitlesAreIgnoredAndTheListIsCapped() throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let history = MediaHistory(directory: dir)
        history.record(track(""))
        #expect(history.tracks.isEmpty)
        for index in 0..<(MediaHistory.limit + 5) { history.record(track("Song \(index)")) }
        #expect(history.tracks.count == MediaHistory.limit)
        #expect(history.tracks.first?.title == "Song \(MediaHistory.limit + 4)")
    }

    @Test func agoLabels() {
        #expect(MediaRecentText.ago(t0, now: t0.addingTimeInterval(20)) == "now")
        #expect(MediaRecentText.ago(t0, now: t0.addingTimeInterval(240)) == "4m")
        #expect(MediaRecentText.ago(t0, now: t0.addingTimeInterval(7200)) == "2h")
        #expect(MediaRecentText.ago(t0, now: t0.addingTimeInterval(200_000)) == "2d")
    }
}

// MARK: - System

struct SystemMathTests {
    @Test func cpuUsageSplitsUserAndSystem() {
        let old = SystemMath.CPUTicks(user: 100, system: 50, idle: 800, nice: 0)
        let new = SystemMath.CPUTicks(user: 130, system: 60, idle: 850, nice: 10)
        let usage = SystemMath.cpuUsage(from: old, to: new)
        #expect(usage.user == 40)
        #expect(usage.system == 10)
        #expect(SystemMath.cpuUsage(from: old, to: old) == (0, 0))
    }

    @Test func ratesIgnoreCountersThatWentBackwards() {
        #expect(SystemMath.rate(from: 1000, to: 3000, seconds: 2) == 1000)
        #expect(SystemMath.rate(from: 3000, to: 1000, seconds: 2) == 0)
        #expect(SystemMath.rate(from: 0, to: 10, seconds: 0) == 0)
    }

    @Test func topProcessesBySortKey() {
        let previous: [Int32: ProcessSample] = [
            1: ProcessSample(pid: 1, name: "a", cpuNanoseconds: 0, residentBytes: 100, diskBytes: 0),
            2: ProcessSample(pid: 2, name: "b", cpuNanoseconds: 0, residentBytes: 900, diskBytes: 0),
        ]
        let current = [
            ProcessSample(pid: 1, name: "a", cpuNanoseconds: 500_000_000, residentBytes: 100, diskBytes: 4000),
            ProcessSample(pid: 2, name: "b", cpuNanoseconds: 100_000_000, residentBytes: 900, diskBytes: 1000),
            ProcessSample(pid: 3, name: "new", cpuNanoseconds: 9_000_000_000, residentBytes: 50, diskBytes: 0),
        ]
        let byCPU = SystemMath.topProcesses(previous: previous, current: current, seconds: 1, sort: .cpu, limit: 2)
        #expect(byCPU.map(\.pid) == [1, 2])
        #expect(byCPU.first?.cpuPercent == 50)
        #expect(SystemMath.topProcesses(previous: previous, current: current, seconds: 1, sort: .memory, limit: 1).map(\.pid) == [2])
        #expect(SystemMath.topProcesses(previous: previous, current: current, seconds: 1, sort: .disk, limit: 1).first?.diskRate == 4000)
    }

    @Test func labels() {
        #expect(SystemMath.bytesPerSecond(2_100_000) == "2.1 MB/s")
        #expect(SystemMath.bytesPerSecond(140_000) == "140 KB/s")
        #expect(SystemMath.bytesPerSecond(0) == "0 KB/s")
        #expect(SystemText.duration(310) == "5 h 10 min")
        #expect(SystemText.duration(42) == "42 min")
        #expect(SystemMath.appending(4, to: [1, 2, 3], count: 3) == [2, 3, 4])
    }

    @Test func memoryNoteNamesSwapWhenInUse() {
        #expect(SystemText.memoryNote(pressure: 1, swapUsed: 0) == "pressure normal")
        #expect(SystemText.memoryNote(pressure: 2, swapUsed: 0) == "pressure high")
        #expect(SystemText.memoryNote(pressure: 4, swapUsed: 0) == "pressure critical")
        #expect(SystemText.memoryNote(pressure: 1, swapUsed: 2 << 30) == "pressure normal · 2 GB swap")
    }

    // A tile's chart runs the full width of the tile from the first sample on (it used to be
    // a sliver at the right edge until a minute of history had built up).
    @Test func graphSpansTheFullWidth() {
        let points = SystemMath.graphPoints([0, 50, 100], width: 200, height: 52, top: 100)
        #expect(points.map(\.x) == [0, 100, 200])
        #expect(points.map(\.y) == [51, 26, 1]) // a 1 pt margin top and bottom
    }

    @Test func graphOfOneSampleIsALevelLine() {
        #expect(SystemMath.graphPoints([50], width: 200, height: 52, top: 100) == [CGPoint(x: 0, y: 26), CGPoint(x: 200, y: 26)])
        #expect(SystemMath.graphPoints([], width: 200, height: 52, top: 100).isEmpty)
    }

    @Test func graphAreaStandsOnTheBaseline() {
        let line = [CGPoint(x: 0, y: 20), CGPoint(x: 100, y: 30), CGPoint(x: 200, y: 10)]
        #expect(SystemMath.graphArea(under: line, height: 52)
                == [CGPoint(x: 0, y: 52)] + line + [CGPoint(x: 200, y: 52)])
        #expect(SystemMath.graphArea(under: [], height: 52).isEmpty)
    }

    @Test func graphClampsToItsScale() {
        #expect(SystemMath.graphPoints([-5, 250], width: 10, height: 52, top: 100).map(\.y) == [51, 1])
    }

    @Test func sortControlLabelsAreShort() {
        #expect(ProcessSort.allCases.map(\.shortLabel) == ["CPU", "Mem", "Disk"])
    }

    @Test func temperatureGroups() {
        let groups = TemperatureGroups.group([
            ("PMU tdie1", 56.6), ("PMU tdie6", 57.5), ("PMU tdev1", -22.1), ("NAND CH0 temp", 46),
            ("gas gauge battery", 34), ("gas gauge battery", 33), ("GPU MTR Temp", 51),
        ])
        #expect(groups.cpu == 57.5)
        #expect(groups.ssd == 46)
        #expect(groups.battery == 33.5)
        #expect(groups.gpu == 51)
        #expect(TemperatureGroups.group([]).cpu == nil)
    }
}

// MARK: - Timers, focus, Agents

struct PolishSmallTests {
    @Test func presetsShortestFirst() {
        #expect(PomodoroPhase.byLength == [.shortBreak, .longBreak, .focus])
    }

    @Test func timerCount() {
        var timers = PomodoroTimerSet()
        #expect(PomodoroText.timerCount(timers) == "1 timer")
        timers.add()
        timers.add()
        #expect(PomodoroText.timerCount(timers) == "Timer 3 of 3")
    }

    @Test @MainActor func gridFocusClampsToTheGrid() {
        #expect(GridFocus.move(nil, count: 5, columns: 6, command: .moveRight) == 0)
        #expect(GridFocus.move(0, count: 5, columns: 6, command: .moveLeft) == 0)
        #expect(GridFocus.move(4, count: 5, columns: 6, command: .moveRight) == 4)
        #expect(GridFocus.move(1, count: 12, columns: 6, command: .moveDown) == 7)
        #expect(GridFocus.move(7, count: 12, columns: 6, command: .moveUp) == 1)
        #expect(GridFocus.move(nil, count: 0, columns: 6, command: .moveDown) == nil)
    }

    @Test @MainActor func sessionsGroupByState() {
        func session(_ id: String, _ status: AgentStatus) -> AgentSession {
            AgentSession(id: id, cwd: "/x/\(id)", status: status, statusText: "", host: nil, startedAt: t0, lastEventAt: t0,
                         recent: [], usage: AgentUsage())
        }
        let groups = AgentSessionGroups.group([session("a", .done), session("b", .needsYou), session("c", .working), session("d", .failed)])
        #expect(groups.map(\.title) == ["NEEDS YOU", "WORKING", "DONE"])
        #expect(groups.last?.sessions.map(\.id) == ["a", "d"])
    }

    @Test @MainActor func toolCallDurations() {
        let call = AgentActivity(id: UUID(), time: t0, text: "Running x", tool: "Bash", detail: "x")
        let next = AgentActivity(id: UUID(), time: t0.addingTimeInterval(5), text: "Edit", tool: "Edit", detail: "y")
        #expect(AgentText.took(call, next: next, stillRunning: false) == "5s")
        #expect(AgentText.took(call, next: nil, stillRunning: true) == "now")
        #expect(AgentText.took(AgentActivity(id: UUID(), time: t0, text: "Prompt submitted"), next: next, stillRunning: false) == "")
        let task = FinishedTask(id: UUID(), sessionID: "s", sessionName: "api", summary: "Done", failed: false, finishedAt: t0,
                                duration: 240, message: "All tests pass.")
        #expect(AgentText.awaySummary(task) == "api in 4m: “All tests pass.”")
    }

    @Test func tomorrowsFirstEvent() {
        let events = [
            CalendarEvent(title: "Lunch", start: t0.addingTimeInterval(3600), end: t0.addingTimeInterval(7200), isAllDay: false),
            CalendarEvent(title: "Holiday", start: t0, end: t0.addingTimeInterval(86_400), isAllDay: true),
            CalendarEvent(title: "Standup", start: t0.addingTimeInterval(1800), end: t0.addingTimeInterval(2700), isAllDay: false),
        ]
        #expect(CalendarService.firstEvent(in: events)?.title == "Standup")
        #expect(CalendarService.firstEvent(in: [events[1]])?.title == "Holiday")
    }
}
