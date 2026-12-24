import Foundation

/// The selected agent's timeline on the Agents page: its own work spans, each subagent, and its
/// Bash runs, as lanes over the last half hour, with markers where it asked for permission or
/// asked you a question. Built from what the hooks already report. Pure — tested.
struct AgentTimeline: Equatable {
    enum Tone: Equatable { case working, done }
    enum MarkerKind: Equatable { case permission, question }

    struct Segment: Identifiable, Equatable {
        let id: String
        var start: Date
        var end: Date
        var tone: Tone
        var label: String
    }

    struct Marker: Equatable {
        var time: Date
        var kind: MarkerKind
        var label: String
    }

    struct Lane: Identifiable, Equatable {
        let id: String
        var title: String
        var isSubagent: Bool
        var segments: [Segment]
        var markers: [Marker] = []
    }

    var start: Date
    var end: Date
    var lanes: [Lane]

    /// Where `date` falls across the window, 0…1.
    func fraction(_ date: Date) -> Double {
        let span = end.timeIntervalSince(start)
        guard span > 0 else { return 0 }
        return min(max(date.timeIntervalSince(start) / span, 0), 1)
    }

    /// Tick times on whole minutes inside the window, every 1, 2, 5 or 10 minutes (the smallest
    /// step that gives at most six), so no minute is skipped or labelled twice.
    var ticks: [Date] {
        let span = end.timeIntervalSince(start)
        guard span > 0 else { return [] }
        let step = ([1, 2, 5, 10].first { span / (Double($0) * 60) <= 6 } ?? 10) * 60
        let first = (start.timeIntervalSinceReferenceDate / Double(step)).rounded(.up) * Double(step)
        return stride(from: first, through: end.timeIntervalSinceReferenceDate, by: Double(step))
            .map(Date.init(timeIntervalSinceReferenceDate:))
    }

    func segment(_ id: String) -> Segment? { lanes.lazy.flatMap(\.segments).first { $0.id == id } }

    static let maxSpan: TimeInterval = 30 * 60
    static let minSpan: TimeInterval = 2 * 60
    /// Events closer than this belong to one work span.
    static let gap: TimeInterval = 90
    /// The shortest drawn span, so a single quick call is still visible and clickable.
    static let minSegment: TimeInterval = 8

    static func build(_ session: AgentSession, now: Date) -> AgentTimeline {
        let live = [.working, .needsYou, .asked].contains(session.status)
        let end = live || now.timeIntervalSince(session.lastEventAt) < maxSpan ? now : session.lastEventAt.addingTimeInterval(60)
        let recent = session.recent.sorted { $0.time < $1.time }
        let earliest = ([recent.first?.time] + session.subagents.map(\.startedAt)).compactMap { $0 }.min() ?? end
        let start = end.addingTimeInterval(-min(maxSpan, max(minSpan, end.timeIntervalSince(earliest) + 30)))

        func clipped(_ segments: [Segment]) -> [Segment] {
            segments.compactMap { segment in
                guard segment.end > start, segment.start < end else { return nil }
                var segment = segment
                segment.start = max(segment.start, start)
                segment.end = min(max(segment.end, segment.start.addingTimeInterval(minSegment)), end)
                return segment
            }
        }

        // The agent's own work: runs of events with no long pause.
        var spans: [Segment] = []
        var runStart: Date?, runEnd: Date?, runCount = 0
        func closeRun() {
            guard let s = runStart, let e = runEnd else { return }
            spans.append(Segment(id: "main-\(Int(s.timeIntervalSince1970))", start: s, end: e, tone: .working,
                                 label: "\(runCount) \(runCount == 1 ? "event" : "events")"))
        }
        for item in recent {
            if let e = runEnd, item.time.timeIntervalSince(e) <= gap {
                runEnd = item.time
                runCount += 1
            } else {
                closeRun()
                runStart = item.time
                runEnd = item.time
                runCount = 1
            }
        }
        // The open run lasts until now while the agent works.
        if session.status == .working { runEnd = now }
        closeRun()

        var markers: [Marker] = recent.filter { $0.text.hasPrefix("Asked to use") }.map { Marker(time: $0.time, kind: .permission, label: $0.text) }
        if session.status == .asked, let question = session.question {
            markers.append(Marker(time: session.lastEventAt, kind: .question, label: question))
        }
        var lanes = [Lane(id: "main", title: "Main agent", isSubagent: false, segments: clipped(spans),
                          markers: markers.filter { $0.time >= start && $0.time <= end })]

        for agent in session.subagents.sorted(by: { $0.startedAt < $1.startedAt }) {
            let segment = Segment(id: "sub-\(agent.id)", start: agent.startedAt, end: agent.finishedAt ?? now,
                                  tone: agent.isRunning ? .working : .done, label: agent.task ?? agent.type)
            lanes.append(Lane(id: "sub-\(agent.id)", title: agent.type, isSubagent: true, segments: clipped([segment])))
        }

        // Bash runs: each lasts until the next event (or now, if it's the last and still running).
        let bash: [Segment] = recent.enumerated().compactMap { index, item in
            guard item.tool == "Bash" else { return nil }
            let next = index + 1 < recent.count ? recent[index + 1].time : (session.status == .working ? now : item.time)
            return Segment(id: "bash-\(item.id)", start: item.time, end: next, tone: .working, label: item.detail ?? "Bash")
        }
        if !bash.isEmpty { lanes.append(Lane(id: "bash", title: "Bash", isSubagent: true, segments: clipped(bash))) }
        return AgentTimeline(start: start, end: end, lanes: lanes)
    }

    /// The agent's events within a segment's time, newest first.
    static func activity(_ session: AgentSession, in segment: Segment?) -> [AgentActivity] {
        let items = session.recent.sorted { $0.time > $1.time }
        guard let segment else { return items }
        return items.filter { $0.time >= segment.start.addingTimeInterval(-1) && $0.time <= segment.end.addingTimeInterval(1) }
    }
}
