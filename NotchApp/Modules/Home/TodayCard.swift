import SwiftUI

/// Home "Today" card (SPEC §2.2, Prototype.dc.html): weekday + date, current weather with the
/// day's high/low, and the next calendar event. Refreshes its services whenever it appears.
struct TodayCard: View {
    let weather: WeatherService
    let calendar: CalendarService

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    // The date only changes at midnight; this ticks once a minute, only while visible.
                    TimelineView(.everyMinute) { context in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(context.date, format: .dateTime.weekday(.wide))
                                .font(Theme.Fonts.small)
                                .foregroundStyle(Theme.Colors.textSecondary)
                            Text(context.date, format: .dateTime.month(.abbreviated).day())
                                .font(Theme.Fonts.ui(Theme.FontSize.display, weight: .bold))
                                .tracking(Theme.Size.displayTracking)
                        }
                    }
                    Spacer(minLength: Theme.Spacing.sm)
                    currentWeather
                }
                Spacer(minLength: Theme.Spacing.xs)
                Text(weatherLine)
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .lineLimit(1)
                Spacer(minLength: Theme.Spacing.sm)
                Rectangle().fill(Theme.Colors.divider).frame(height: 1)
                nextEvent
                    .padding(.top, Theme.Spacing.md)
            }
        }
        .onAppear {
            weather.refreshIfStale()
            calendar.refresh()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Today")
    }

    @ViewBuilder private var currentWeather: some View {
        if let snapshot = weather.snapshot {
            VStack(alignment: .trailing, spacing: 2) {
                Image(systemName: snapshot.condition.symbolName(isDay: snapshot.isDay))
                    .symbolRenderingMode(.hierarchical)
                    .font(Theme.Fonts.ui(Theme.FontSize.headline))
                    .foregroundStyle(snapshot.condition == .clear && snapshot.isDay ? Theme.Colors.weatherSun : Theme.Colors.textSecondary)
                    .accessibilityHidden(true)
                Text("\(Int(snapshot.temperature.rounded()))°")
                    .font(Theme.Fonts.ui(Theme.Size.temperature, weight: .semibold))
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(Int(snapshot.temperature.rounded())) degrees, \(snapshot.condition.label)")
        }
    }

    private var weatherLine: String {
        guard let snapshot = weather.snapshot else {
            return weather.isFailing ? "\(weather.location.name) · Weather unavailable" : weather.location.name
        }
        return "\(weather.location.name) · H \(Int(snapshot.high.rounded()))° L \(Int(snapshot.low.rounded()))° · \(snapshot.condition.label)"
    }

    @ViewBuilder private var nextEvent: some View {
        HStack(spacing: Theme.Spacing.sm) {
            RoundedRectangle(cornerRadius: Theme.Size.eventBarRadius)
                .fill(eventColor)
                .frame(width: Theme.Size.eventBarWidth, height: Theme.Size.eventBarHeight)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(eventTitle)
                    .font(Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold))
                    .lineLimit(1)
                if let detail = eventDetail {
                    Text(detail)
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.Colors.textTertiary)
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            // Today's next (or current) meeting with a call link.
            if let link = calendar.nextEvent?.link {
                Button("Join") { NSWorkspace.shared.open(link.url) }
                    .buttonStyle(PeekButtonStyle(prominent: true))
                    .fixedSize()
                    .accessibilityLabel("Join \(link.service) call")
            }
        }
    }

    /// Today's next event, else tomorrow's first.
    private var shownEvent: CalendarEvent? { calendar.nextEvent ?? calendar.tomorrowEvent }

    private var eventTitle: String {
        switch calendar.access {
        case .granted: shownEvent?.title ?? "No more events today"
        case .denied: "Calendar access is off"
        case .notDetermined: "Calendar"
        }
    }

    private var eventDetail: String? {
        switch calendar.access {
        case .granted:
            guard let event = shownEvent else { return nil }
            let tomorrow = calendar.nextEvent == nil ? "No more events today · Tomorrow " : ""
            if event.isAllDay { return tomorrow + "all day" }
            return tomorrow + (event.start..<event.end).formatted(.interval.hour().minute())
        case .denied:
            return "Allow in System Settings › Privacy & Security › Calendars"
        case .notDetermined:
            return "Waiting for access…"
        }
    }

    private var eventColor: Color {
        guard calendar.access == .granted, let rgb = shownEvent?.color else { return Theme.Colors.statusIdle }
        return Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}
