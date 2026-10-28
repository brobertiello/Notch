import SwiftUI

/// Hover-peek content: art, title/artist, thin progress, transport.
struct MediaPeek: View {
    let controller: MediaController

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            ArtworkView(image: controller.artwork, size: Theme.Size.mediaArtPeek, cornerRadius: Theme.Radius.control)
            if let nowPlaying = controller.nowPlaying {
                VStack(alignment: .leading, spacing: 2) {
                    Text(nowPlaying.title).font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
                    if let artist = nowPlaying.artist {
                        Text(artist).font(Theme.Fonts.small).foregroundStyle(Theme.Colors.textSecondary)
                    }
                    PlaybackClock(isPlaying: nowPlaying.isPlaying) { date in
                        ProgressLine(fraction: nowPlaying.progress(at: date) ?? 0, height: Theme.Size.mediaProgressPeek)
                    }
                    .padding(.top, Theme.Spacing.xs)
                }
                .lineLimit(1)
            } else {
                Text("Nothing playing").font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
                Spacer(minLength: 0)
            }
            Button { controller.previous() } label: { Image(systemName: "backward.fill") }
                .buttonStyle(PeekIconButtonStyle()).accessibilityLabel("Previous track")
            Button { controller.togglePlayPause() } label: { Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill") }
                .buttonStyle(PeekIconButtonStyle()).accessibilityLabel(controller.isPlaying ? "Pause" : "Play")
            Button { controller.next() } label: { Image(systemName: "forward.fill") }
                .buttonStyle(PeekIconButtonStyle()).accessibilityLabel("Next track")
        }
    }
}
