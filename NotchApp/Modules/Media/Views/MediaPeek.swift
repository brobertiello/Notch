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
            if let inApp = controller.inAppState {
                // Web page media: ±10 s, mute, Picture in Picture.
                Button { controller.previous() } label: { Image(systemName: "gobackward.10") }
                    .buttonStyle(PeekIconButtonStyle()).accessibilityLabel("Back 10 seconds")
                playPause
                Button { controller.next() } label: { Image(systemName: "goforward.10") }
                    .buttonStyle(PeekIconButtonStyle()).accessibilityLabel("Forward 10 seconds")
                Button { controller.toggleMute() } label: { Image(systemName: inApp.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill") }
                    .buttonStyle(PeekIconButtonStyle()).accessibilityLabel(inApp.isMuted ? "Unmute" : "Mute")
                if inApp.hasVideo {
                    Button { controller.togglePictureInPicture() } label: { Image(systemName: inApp.isPictureInPicture ? "pip.exit" : "pip.enter") }
                        .buttonStyle(PeekIconButtonStyle())
                        .accessibilityLabel(inApp.isPictureInPicture ? "Back to the notch" : "Picture in Picture")
                }
            } else {
                Button { controller.previous() } label: { Image(systemName: "backward.fill") }
                    .buttonStyle(PeekIconButtonStyle()).accessibilityLabel("Previous track")
                playPause
                Button { controller.next() } label: { Image(systemName: "forward.fill") }
                    .buttonStyle(PeekIconButtonStyle()).accessibilityLabel("Next track")
            }
        }
    }

    private var playPause: some View {
        Button { controller.togglePlayPause() } label: { Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill") }
            .buttonStyle(PeekIconButtonStyle()).accessibilityLabel(controller.isPlaying ? "Pause" : "Play")
    }
}
