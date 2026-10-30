import AppKit
import EventKit
import Observation

/// A calendar event reduced to what the Today card shows. Sendable value type.
struct CalendarEvent: Equatable, Sendable {
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    /// Calendar color as sRGB components (NSColor isn't Sendable).
    var color: RGB?
    /// EventKit's identifier, for telling occurrences apart.
    var id = ""
    /// A Zoom / Meet / Teams / Webex / FaceTime link found in the event.
    var link: Meetings.Link?

    struct RGB: Equatable, Sendable {
        var red: Double, green: Double, blue: Double
    }
}

/// The next event today from EventKit (SPEC §2.2 Today card). Refreshes when the Home page
/// appears and whenever the calendar database changes; nothing runs otherwise.
@MainActor
@Observable
final class CalendarService {
    enum Access: Equatable, Sendable { case notDetermined, granted, denied }

    private(set) var access: Access
    private(set) var nextEvent: CalendarEvent?
    /// Tomorrow's first event, shown once today has nothing left.
    private(set) var tomorrowEvent: CalendarEvent?

    /// The meeting heads-up showing in the closed notch, if any.
    private(set) var headsUp: Meetings.HeadsUp?
    /// How long before a meeting the heads-up shows; nil turns it off. Set by `HomeModule`.
    @ObservationIgnored var headsUpLead: TimeInterval? {
        didSet { if headsUpLead != oldValue { updateHeadsUp() } }
    }
    @ObservationIgnored var onHeadsUpChange: ((Meetings.HeadsUp?) -> Void)?

    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var changeObserver: NSObjectProtocol?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    /// One sleep until the next heads-up starts or ends — not a poll.
    @ObservationIgnored private var headsUpTask: Task<Void, Never>?
    @ObservationIgnored private var dismissedHeadsUps: Set<String> = []
    /// How long after a meeting starts its heads-up stays (unless it ends sooner).
    private static let headsUpGrace: TimeInterval = 5 * 60
    @ObservationIgnored private var isRequesting = false
    @ObservationIgnored private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
        access = Self.access(for: EKEventStore.authorizationStatus(for: .event))
    }

    func start() {
        guard changeObserver == nil else { return }
        changeObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        // Timers don't fire on time across sleep; recheck on wake.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateHeadsUp() }
        }
        updateHeadsUp()
    }

    func stop() {
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        changeObserver = nil
        wakeObserver = nil
        headsUpTask?.cancel()
        setHeadsUp(nil)
    }

    /// Hides the current heads-up for good (swipe or ×).
    func dismissHeadsUp() {
        guard let headsUp else { return }
        dismissedHeadsUps.insert(headsUp.event.key)
        updateHeadsUp()
    }

    /// Shows the heads-up that's due, and sleeps until the next change. Never asks for access.
    private func updateHeadsUp() {
        headsUpTask?.cancel()
        guard changeObserver != nil, let lead = headsUpLead, Self.access(for: EKEventStore.authorizationStatus(for: .event)) == .granted else {
            setHeadsUp(nil)
            return
        }
        let date = now()
        let events = loadRange(from: date.addingTimeInterval(-Self.headsUpGrace), to: date.addingTimeInterval(lead + 86_400))
        let next = Meetings.headsUp(in: events, now: date, lead: lead, grace: Self.headsUpGrace, dismissed: dismissedHeadsUps)
        let due = next.map { $0.showAt <= date } ?? false
        setHeadsUp(due ? next : nil)
        guard let next else { return }
        let wake = due ? next.hideAt : next.showAt
        headsUpTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, wake.timeIntervalSince(date))))
            guard !Task.isCancelled else { return }
            self?.updateHeadsUp()
        }
    }

    private func setHeadsUp(_ value: Meetings.HeadsUp?) {
        guard value != headsUp else { return }
        headsUp = value
        onHeadsUpChange?(value)
    }

    /// Asks for access the first time (from the Home page, so the prompt has context), then
    /// reloads the next event.
    func refresh() {
        access = Self.access(for: EKEventStore.authorizationStatus(for: .event))
        switch access {
        case .granted:
            nextEvent = Self.nextEvent(in: loadToday(), now: now())
            tomorrowEvent = nextEvent == nil ? Self.firstEvent(in: loadDay(offset: 1)) : nil
            updateHeadsUp()
        case .denied:
            nextEvent = nil
            tomorrowEvent = nil
        case .notDetermined:
            requestAccess()
        }
    }

    private func requestAccess() {
        guard !isRequesting else { return }
        isRequesting = true
        Task { [weak self] in
            let granted = (try? await self?.store.requestFullAccessToEvents()) ?? false
            guard let self else { return }
            isRequesting = false
            access = granted ? .granted : .denied
            if granted { refresh() }
        }
    }

    private func loadToday() -> [CalendarEvent] { loadDay(offset: 0) }

    private func loadDay(offset: Int) -> [CalendarEvent] {
        let calendar = Calendar.current
        guard let date = calendar.date(byAdding: .day, value: offset, to: now()) else { return [] }
        let startOfDay = calendar.startOfDay(for: date)
        guard let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) else { return [] }
        return loadRange(from: startOfDay, to: endOfDay)
    }

    private func loadRange(from start: Date, to end: Date) -> [CalendarEvent] {
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate).map { event in
            let color = event.calendar?.color?.usingColorSpace(.sRGB)
            return CalendarEvent(
                title: event.title ?? "Untitled",
                start: event.startDate,
                end: event.endDate,
                isAllDay: event.isAllDay,
                color: color.map { .init(red: $0.redComponent, green: $0.greenComponent, blue: $0.blueComponent) },
                id: event.eventIdentifier ?? "",
                link: Meetings.link(url: event.url, location: event.location, notes: event.notes)
            )
        }
    }

    // MARK: Pure (unit-tested)

    nonisolated static func access(for status: EKAuthorizationStatus) -> Access {
        switch status {
        case .fullAccess, .authorized: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    /// A day's first timed event, else its first all-day one.
    nonisolated static func firstEvent(in events: [CalendarEvent]) -> CalendarEvent? {
        let byStart: (CalendarEvent, CalendarEvent) -> Bool = { $0.start == $1.start ? $0.title < $1.title : $0.start < $1.start }
        return events.filter { !$0.isAllDay }.min(by: byStart) ?? events.filter(\.isAllDay).min(by: byStart)
    }

    /// The event in progress or the next one to start, among today's timed events that haven't
    /// ended; all-day events only if no timed event is left.
    nonisolated static func nextEvent(in events: [CalendarEvent], now: Date) -> CalendarEvent? {
        let remaining = events.filter { $0.end > now }
        let byStart: (CalendarEvent, CalendarEvent) -> Bool = { $0.start == $1.start ? $0.title < $1.title : $0.start < $1.start }
        return remaining.filter { !$0.isAllDay }.min(by: byStart) ?? remaining.filter(\.isAllDay).min(by: byStart)
    }
}
