import SwiftUI

/// Closed-notch left ear: 20 pt album art (SPEC §1.1).
struct MediaEarLeft: View {
    let controller: MediaController

    var body: some View {
        ArtworkView(image: controller.artwork, size: Theme.Size.mediaArtEar, cornerRadius: Theme.Radius.albumArtSmall)
    }
}

/// Closed-notch right ear: 5-bar live waveform.
struct MediaEarRight: View {
    let controller: MediaController

    var body: some View {
        WaveformView(barCount: 5, color: Theme.Colors.statusDone, maxHeight: Theme.Size.mediaWaveformEarHeight,
                     barWidth: Theme.Size.mediaWaveformEarBar, spacing: Theme.Size.mediaWaveformEarGap,
                     isPlaying: controller.isPlaying)
            .accessibilityHidden(true)
    }
}
