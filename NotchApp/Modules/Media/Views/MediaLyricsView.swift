import SwiftUI

/// Lyrics under the player: time-synced lines follow the song (the current one bright, the view
/// keeping it in the middle), plain lyrics just scroll. Looks the song up when it appears and when
/// the track changes; stops when it goes away.
struct MediaLyricsView: View {
    let service: LyricsService
    let nowPlaying: NowPlaying
    /// The compact layout's short card: fewer lines around the current one, centered.
    let compact: Bool

    var body: some View {
        Group {
            switch service.state {
            case .found(let lyrics):
                if lyrics.isInstrumental {
                    message("♪ Instrumental")
                } else if let lines = lyrics.synced {
                    SyncedLyrics(lines: lines, lyrics: lyrics, nowPlaying: nowPlaying, compact: compact)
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
        .onAppear { service.load(nowPlaying) }
        .onChange(of: nowPlaying.trackKey) { service.load(nowPlaying) }
        .onDisappear { service.stop() }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(Theme.Fonts.small)
            .foregroundStyle(Theme.Colors.textTertiary)
    }
}

private struct SyncedLyrics: View {
    let lines: [Lyrics.Line]
    let lyrics: Lyrics
    let nowPlaying: NowPlaying
    let compact: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: Theme.Motion.lyricsTick)) { context in
            let current = nowPlaying.elapsed(at: context.date).flatMap(lyrics.currentIndex(at:))
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: compact ? Theme.Spacing.xs : Theme.Spacing.sm) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                            Text(line.text.isEmpty ? "♪" : line.text)
                                .font(Theme.Fonts.ui(compact ? Theme.FontSize.body : Theme.FontSize.small,
                                                     weight: index == current ? .semibold : .regular))
                                .foregroundStyle(index == current ? Theme.Colors.textPrimary
                                                 : (current.map { index < $0 } ?? false) ? Theme.Colors.textQuaternary : Theme.Colors.textTertiary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(index)
                        }
                    }
                    .padding(.vertical, Theme.Spacing.md)
                }
                .scrollDisabled(nowPlaying.isPlaying)
                .onChange(of: current) { _, index in
                    guard let index else { return }
                    withAnimation(Theme.Motion.switchAnimation) { proxy.scrollTo(index, anchor: .center) }
                }
                .onAppear { if let current { proxy.scrollTo(current, anchor: .center) } }
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.15),
                                             .init(color: .black, location: 0.85), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Lyrics")
            .accessibilityValue(current.map { lines[$0].text } ?? "")
        }
    }
}
