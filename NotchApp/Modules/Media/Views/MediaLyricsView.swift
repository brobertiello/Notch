import SwiftUI

/// Lyrics under the player: time-synced lines follow the song (see `SyncedLyrics`), plain lyrics
/// just scroll. Looks the song up when it appears and when
/// the track changes; stops when it goes away.
struct MediaLyricsView: View {
    let controller: MediaController
    let nowPlaying: NowPlaying
    /// The compact layout's card under the player (larger lines) rather than the large layout's list.
    let compact: Bool

    private var service: LyricsService { controller.lyrics }

    var body: some View {
        Group {
            switch service.state {
            case .found(let lyrics):
                if lyrics.isInstrumental {
                    message("♪ Instrumental")
                } else if let lines = lyrics.synced {
                    SyncedLyrics(lines: lines, lyrics: lyrics, nowPlaying: nowPlaying, compact: compact) { controller.seek(to: $0) }
                } else if let plain = lyrics.plain {
                    ScrollView(.vertical, showsIndicators: false) {
                        Text(plain)
                            .font(Theme.Fonts.small)
                            .foregroundStyle(Theme.Colors.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
            case .loading, .idle:
                message("Looking up lyrics…")
            case .notFound:
                message("No lyrics found for this song")
            case .failed:
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    message("Lyrics are unavailable right now")
                    Button("Try Again") {
                        service.stop()
                        service.load(nowPlaying)
                    }
                    .buttonStyle(PeekButtonStyle())
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            service.load(nowPlaying)
            controller.needsExactPosition(true)
        }
        .onChange(of: nowPlaying.trackKey) { service.load(nowPlaying) }
        .onDisappear {
            service.stop()
            controller.needsExactPosition(false)
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(Theme.Fonts.small)
            .foregroundStyle(Theme.Colors.textTertiary)
    }
}

/// Time-synced lyrics as four centered lines: the one just sung, the one being sung (it fills in
/// left to right as it's sung), and the next two. Clicking a line jumps the song to it; the lines
/// roll up as the song moves on.
private struct SyncedLyrics: View {
    let lines: [Lyrics.Line]
    let lyrics: Lyrics
    let nowPlaying: NowPlaying
    let compact: Bool
    let onSeek: (TimeInterval) -> Void

    var body: some View {
        TimelineView(LyricsSchedule(lineDates: lineDates, isPlaying: nowPlaying.isPlaying)) { context in
            // A little ahead, so a line has rolled into place as it's sung.
            let time = (nowPlaying.elapsed(at: context.date) ?? 0) + (nowPlaying.isPlaying ? Theme.Motion.lyricsLead : 0)
            let window = lyrics.window(at: time)
            let progress = lyrics.lineProgress(at: time, duration: nowPlaying.duration)
            VStack(spacing: compact ? Theme.Spacing.sm : Theme.Spacing.xs) {
                if let previous = window.previous {
                    line(previous, role: .previous)
                }
                if let current = window.current {
                    line(current, role: .current(progress))
                } else {
                    // Before the first line: a rest, then what's coming.
                    LyricLine(text: "♪", role: .current(0), compact: compact, isPlaying: nowPlaying.isPlaying, action: nil)
                        .id(-1)
                }
                ForEach(Array(window.upcoming.enumerated()), id: \.element) { offset, index in
                    line(index, role: offset == 0 ? .next : .later)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(Theme.Motion.switchAnimation, value: window)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Lyrics")
        }
    }

    /// When each line still to come starts (lead included), so it switches on time rather than on
    /// the next tick.
    private var lineDates: [Date] {
        lines.compactMap { nowPlaying.date(reaching: $0.time - Theme.Motion.lyricsLead) }
    }

    private func line(_ index: Int, role: LyricLine.Role) -> some View {
        LyricLine(text: lines[index].text, role: role, compact: compact, isPlaying: nowPlaying.isPlaying) {
            onSeek(lines[index].time)
        }
        .id(index)
        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                removal: .move(edge: .top).combined(with: .opacity)))
    }
}

private struct LyricLine: View {
    enum Role: Equatable {
        case previous, current(Double), next, later
    }

    let text: String
    let role: Role
    let compact: Bool
    let isPlaying: Bool
    let action: (() -> Void)?
    @State private var isHovering = false

    var body: some View {
        let label = label
            .lineLimit(1)
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .fill(Theme.Colors.chip.opacity(isHovering && action != nil ? 0.6 : 0)))
            .contentShape(Rectangle())
        if let action {
            Button(action: action) { label }
                .buttonStyle(.plain)
                .onHover { isHovering = $0 }
                .help("Jump to this line")
                .accessibilityLabel(text.isEmpty ? "Instrumental break" : text)
                .accessibilityHint("Jumps the song to this line")
                .accessibilityAddTraits(role == .next || role == .later || role == .previous ? [] : .isSelected)
        } else {
            label.accessibilityHidden(true)
        }
    }

    @ViewBuilder private var label: some View {
        let shown = text.isEmpty ? "♪" : text
        switch role {
        case .current(let progress):
            // Sung part bright, the rest dim; the bright copy is revealed left to right.
            let font = Theme.Fonts.ui(compact ? Theme.FontSize.lyricsLine : Theme.FontSize.lyricsLineSmall, weight: .bold)
            Text(shown).font(font).foregroundStyle(Theme.Colors.textQuaternary)
                .minimumScaleFactor(0.6)
                .overlay {
                    Text(shown).font(font).foregroundStyle(Theme.Colors.textPrimary)
                        .minimumScaleFactor(0.6)
                        .mask(alignment: .leading) {
                            GeometryReader { proxy in
                                Rectangle().frame(width: proxy.size.width * progress)
                            }
                        }
                        .animation(isPlaying && progress > 0 ? .linear(duration: Theme.Motion.lyricsTick) : nil, value: progress)
                }
        case .previous:
            Text(shown).font(Theme.Fonts.ui(compact ? Theme.FontSize.section : Theme.FontSize.small))
                .foregroundStyle(Theme.Colors.textQuaternary)
        case .next:
            Text(shown).font(Theme.Fonts.ui(compact ? Theme.FontSize.title : Theme.FontSize.body))
                .foregroundStyle(Theme.Colors.textSecondary)
        case .later:
            Text(shown).font(Theme.Fonts.ui(compact ? Theme.FontSize.section : Theme.FontSize.small))
                .foregroundStyle(Theme.Colors.textTertiary)
        }
    }
}

/// Redraws every `lyricsTick` while playing (the sung part fills in) and exactly when each line
/// starts; once while paused.
private struct LyricsSchedule: TimelineSchedule {
    let lineDates: [Date]
    let isPlaying: Bool

    func entries(from start: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        guard isPlaying else { return AnyIterator([start].makeIterator()) }
        var tick = start
        var upcoming = lineDates.drop { $0 <= start }
        return AnyIterator {
            if let line = upcoming.first, line < tick {
                upcoming = upcoming.dropFirst()
                return line
            }
            defer { tick = tick.addingTimeInterval(Theme.Motion.lyricsTick) }
            return tick
        }
    }
}
