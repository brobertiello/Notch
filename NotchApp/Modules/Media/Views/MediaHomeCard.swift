import SwiftUI

/// Home row-1 "Now playing" card.
struct MediaHomeCard: View {
    let controller: MediaController

    var body: some View {
        Card {
            if let nowPlaying = controller.nowPlaying {
                HStack(spacing: Theme.Spacing.lg) {
                    ArtworkView(image: controller.artwork, size: Theme.Size.mediaArtHome, cornerRadius: Theme.Radius.albumArt)
                    details(nowPlaying)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                PlaceholderContent(icon: "music.note", title: "Nothing playing",
                                   detail: "Play something in Spotify, Music or a browser")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Now playing")
    }

    private func details(_ nowPlaying: NowPlaying) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(nowPlaying.sourceName)
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.textTertiary)
            Text(nowPlaying.title)
                .font(Theme.Fonts.ui(Theme.FontSize.title, weight: .semibold))
                .padding(.top, Theme.Spacing.xs)
            if let artist = nowPlaying.artist {
                Text(artist)
                    .font(Theme.Fonts.body)
                    .foregroundStyle(Theme.Colors.textSecondary)
            }
            PlaybackClock(isPlaying: nowPlaying.isPlaying) { date in
                VStack(spacing: Theme.Spacing.xs) {
                    ProgressLine(fraction: nowPlaying.progress(at: date) ?? 0, height: Theme.Size.mediaProgressHome)
                    PlaybackTimes(nowPlaying: nowPlaying, date: date)
                }
            }
            .padding(.top, Theme.Spacing.lg)
            TransportControls(controller: controller)
                .frame(maxWidth: .infinity)
                .padding(.top, Theme.Spacing.sm)
        }
        .lineLimit(1)
    }
}
