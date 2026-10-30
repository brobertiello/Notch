import Foundation

/// Video-call links in calendar events, and when a meeting's heads-up shows. Pure — tested.
enum Meetings {
    struct Link: Equatable, Sendable {
        var url: URL
        /// "Zoom", "Meet", "Teams", "Webex", "FaceTime".
        var service: String
    }

    private static let patterns: [(service: String, regex: String)] = [
        ("Zoom", #"https://[a-z0-9.-]*zoom\.us/(j|my|w|s)/[^\s<>"]+"#),
        ("Meet", #"https://meet\.google\.com/[a-z]{3}-[a-z]{4}-[a-z]{3}[^\s<>"]*"#),
        ("Teams", #"https://teams\.(microsoft|live)\.com/(l/meetup-join|meet)/[^\s<>"]+"#),
        ("Webex", #"https://[a-z0-9.-]*webex\.com/[^\s<>"]+"#),
        ("FaceTime", #"https://facetime\.apple\.com/join[^\s<>"]+"#),
    ]

    /// The first call link in the event's URL field, location, then notes.
    static func link(url: URL?, location: String?, notes: String?) -> Link? {
        for text in [url?.absoluteString, location, notes].compactMap({ $0 }) {
            for (service, pattern) in patterns {
                guard let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { continue }
                // Trailing punctuation from prose ("…/j/123).") isn't part of the link.
                let raw = String(text[range]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:)]>'"))
                if let url = URL(string: raw) { return Link(url: url, service: service) }
            }
        }
        return nil
    }

    /// The heads-up to show: the first timed event whose window — from `lead` before it starts until
    /// `grace` after (or its end, if sooner) — hasn't passed. `showAt` may be in the future.
    struct HeadsUp: Equatable, Sendable {
        var event: CalendarEvent
        var showAt: Date
        var hideAt: Date
    }

    static func headsUp(in events: [CalendarEvent], now: Date, lead: TimeInterval, grace: TimeInterval,
                        dismissed: Set<String> = []) -> HeadsUp? {
        events
            .filter { !$0.isAllDay && !dismissed.contains($0.key) }
            .map { HeadsUp(event: $0, showAt: $0.start.addingTimeInterval(-lead), hideAt: min($0.start.addingTimeInterval(grace), $0.end)) }
            .filter { $0.hideAt > now }
            .min { $0.event.start == $1.event.start ? $0.event.title < $1.event.title : $0.event.start < $1.event.start }
    }

    /// "in 4 min", "in 1 min", "now", "2 min ago".
    static func countdown(to start: Date, now: Date) -> String {
        let seconds = start.timeIntervalSince(now)
        if seconds > 30 { return "in \(Int((seconds / 60).rounded(.up))) min" }
        if seconds > -60 { return "now" }
        return "\(Int((-seconds / 60).rounded(.down))) min ago"
    }
}

extension CalendarEvent {
    /// Identifies one occurrence (a repeating event's occurrences share an identifier).
    var key: String { "\(id)@\(start.timeIntervalSince1970)" }
}
