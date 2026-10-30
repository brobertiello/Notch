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

    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var changeObserver: NSObjectProtocol?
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
    }

    func stop() {
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
        changeObserver = nil
    }

    /// Asks for access the first time (from the Home page, so the prompt has context), then
    /// reloads the next event.
    func refresh() {
        access = Self.access(for: EKEventStore.authorizationStatus(for: .event))
        switch access {
        case .granted:
            nextEvent = Self.nextEvent(in: loadToday(), now: now())
            tomorrowEvent = nextEvent == nil ? Self.firstEvent(in: loadDay(offset: 1)) : nil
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
        let predicate = store.predicateForEvents(withStart: startOfDay, end: endOfDay, calendars: nil)
        return store.events(matching: predicate).map { event in
            let color = event.calendar?.color?.usingColorSpace(.sRGB)
            return CalendarEvent(
                title: event.title ?? "Untitled",
                start: event.startDate,
                end: event.endDate,
                isAllDay: event.isAllDay,
                color: color.map { .init(red: $0.redComponent, green: $0.greenComponent, blue: $0.blueComponent) }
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
