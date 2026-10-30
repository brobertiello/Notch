import SwiftUI

/// Media tab: now-playing card (art, source picker, scrubber, transport) | Up next + volume.
struct MediaPage: View {
    let controller: MediaController
    let volume: SystemVolume

    /// Prototype flex ratios (1.4 : 0.8).
    private static let mainShare: CGFloat = 1.4 / 2.2

    var body: some View {
        Group {
            if let nowPlaying = controller.nowPlaying {
                GeometryReader { proxy in
                    HStack(spacing: Theme.Spacing.lg) {
                        NowPlayingCard(controller: controller, nowPlaying: nowPlaying)
                            .frame(width: (proxy.size.width - Theme.Spacing.lg) * Self.mainShare)
                        UpNextCard(controller: controller, volume: volume, nowPlaying: nowPlaying)
                    }
                }
            } else {
                MediaEmptyState(controller: controller)
            }
        }
        .onAppear { controller.refreshUpNext() }
        .onChange(of: controller.nowPlaying?.trackKey) { controller.refreshUpNext() }
    }
}

private struct NowPlayingCard: View {
    let controller: MediaController
    let nowPlaying: NowPlaying

    var body: some View {
        Card(padding: Theme.Spacing.xxl) {
            HStack(alignment: .top, spacing: Theme.Spacing.xxl) {
                ArtworkView(image: controller.artwork, size: Theme.Size.mediaArtPage, cornerRadius: Theme.Radius.albumArtLarge)
                VStack(alignment: .leading, spacing: 0) {
                    SourcePicker(controller: controller, current: nowPlaying.source)
                    Text(nowPlaying.title)
                        .font(Theme.Fonts.ui(Theme.FontSize.headline, weight: .bold))
                        .lineLimit(2)
                        .padding(.top, Theme.Spacing.xl)
                    if let artist = nowPlaying.artist {
                        Text(artist)
                            .font(Theme.Fonts.title)
                            .foregroundStyle(Theme.Colors.textSecondary)
                            .lineLimit(1)
                    }
                    WaveformView(barCount: 9, color: Theme.Colors.statusDone, maxHeight: Theme.Size.mediaWaveformPageHeight,
                                 barWidth: Theme.Size.mediaWaveformPageBar, spacing: Theme.Size.mediaWaveformPageGap,
                                 isPlaying: nowPlaying.isPlaying)
                        .accessibilityHidden(true)
                        .padding(.top, Theme.Spacing.xl)
                    Spacer(minLength: Theme.Spacing.md)
                    PageScrubber(controller: controller, nowPlaying: nowPlaying)
                    TransportControls(controller: controller, large: true)
                        .frame(maxWidth: .infinity)
                        .padding(.top, Theme.Spacing.md)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Now playing")
    }
}

/// Spotify / Apple Music / Browser chips. Selected = current source; players that aren't
/// running are disabled; Browser can't be targeted, so it's never actionable.
private struct SourcePicker: View {
    let controller: MediaController
    let current: MediaSourceKind?

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            ForEach(kinds, id: \.self) { kind in
                let isSelected = kind == current
                Button {
                    if !isSelected { controller.select(kind) }
                } label: {
                    Text(kind.displayName)
                }
                .buttonStyle(SourceChipStyle(isSelected: isSelected))
                .disabled(kind == .browser || kind == .web || !controller.runningSources.contains(kind))
                .help(help(for: kind, isSelected: isSelected))
                .accessibilityHint(help(for: kind, isSelected: isSelected))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    /// Notch's own Web page gets a chip only while it's the one playing — and then, to fit, only
    /// the players that could take over are listed beside it.
    private var kinds: [MediaSourceKind] {
        guard current == .web else { return MediaSourceKind.allCases.filter { $0 != .web } }
        return MediaSourceKind.allCases.filter { $0 == .web || ($0 != .browser && controller.runningSources.contains($0)) }
    }

    private func help(for kind: MediaSourceKind, isSelected: Bool) -> String {
        if isSelected { return "Playing from \(kind.displayName)" }
        if kind == .browser { return "Browser playback can't be switched to from here" }
        if !controller.runningSources.contains(kind) { return "\(kind.displayName) isn't running" }
        return "Play in \(kind.displayName)"
    }
}

private struct SourceChipStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        SourceChip(configuration: configuration, isSelected: isSelected)
    }
}

private struct SourceChip: View {
    let configuration: ButtonStyleConfiguration
    let isSelected: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(Theme.Fonts.ui(Theme.FontSize.caption, weight: isSelected ? .semibold : .regular))
            .foregroundStyle(foreground)
            .padding(.vertical, Theme.Spacing.xs)
            .padding(.horizontal, Theme.Spacing.md)
            .background(Capsule().fill(isSelected ? Theme.Colors.textPrimary : Theme.Colors.chip))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .frame(minHeight: Theme.Size.minTouchTarget)
            .contentShape(Rectangle())
            .fixedSize()
    }

    private var foreground: Color {
        if isSelected { return Theme.Colors.textOnAccent }
        return isEnabled ? Theme.Colors.chipText : Theme.Colors.textQuaternary
    }
}

/// Scrubber + elapsed / -remaining. Seeks only on release.
private struct PageScrubber: View {
    let controller: MediaController
    let nowPlaying: NowPlaying
    @State private var dragFraction: Double?

    var body: some View {
        PlaybackClock(isPlaying: nowPlaying.isPlaying) { date in
            VStack(spacing: Theme.Spacing.sm) {
                if let duration = nowPlaying.duration, duration > 0 {
                    let fraction = dragFraction ?? nowPlaying.progress(at: date) ?? 0
                    ScrubBar(
                        fraction: fraction,
                        height: Theme.Size.mediaProgressPage,
                        label: "Playback position",
                        valueDescription: "\(MediaTimeFormat.string(fraction * duration)) of \(MediaTimeFormat.string(duration))",
                        onChanged: { dragFraction = $0 },
                        onEnded: { value in
                            dragFraction = nil
                            controller.seek(to: value * duration)
                        }
                    )
                } else {
                    ProgressLine(fraction: 0, height: Theme.Size.mediaProgressPage)
                }
                PlaybackTimes(nowPlaying: nowPlaying, date: date,
                              elapsedOverride: dragFraction.flatMap { fraction in nowPlaying.duration.map { fraction * $0 } })
            }
        }
    }
}

private struct UpNextCard: View {
    let controller: MediaController
    let volume: SystemVolume
    let nowPlaying: NowPlaying

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text("Up next")
                    .font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if let inApp = controller.inAppState {
                    note("Playing in the Web page" + (inApp.site.map { " · \($0)" } ?? ""))
                    InAppPlaybackButtons(controller: controller, state: inApp)
                } else if !controller.upNextAvailable {
                    note("Up next isn't available for \(nowPlaying.sourceName)")
                } else if controller.upNext.isEmpty {
                    note("Nothing queued")
                } else {
                    ForEach(controller.upNext.prefix(3)) { item in
                        QueueRow(item: item) { controller.play(item) }
                    }
                }
                Spacer(minLength: 0)
                if volume.isAvailable {
                    VolumeRow(volume: volume)
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.Fonts.small)
            .foregroundStyle(Theme.Colors.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Mute and Picture in Picture for the Web page's media.
private struct InAppPlaybackButtons: View {
    let controller: MediaController
    let state: InAppPlayback.State

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Button(state.isMuted ? "Unmute" : "Mute", systemImage: state.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill") {
                controller.toggleMute()
            }
            if state.hasVideo {
                Button(state.isPictureInPicture ? "Back to Notch" : "Picture in Picture",
                       systemImage: state.isPictureInPicture ? "pip.exit" : "pip.enter") {
                    controller.togglePictureInPicture()
                }
            }
        }
        .buttonStyle(PeekButtonStyle())
    }
}

private struct QueueRow: View {
    let item: QueueItem
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.md) {
                ArtworkView(image: nil, size: Theme.Size.mediaArtQueue, cornerRadius: Theme.Radius.albumArtSmall,
                            placeholderFill: Theme.Colors.chip)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
                    if let artist = item.artist {
                        Text(artist).font(Theme.Fonts.caption).foregroundStyle(Theme.Colors.textTertiary)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(Theme.Size.rowPaddingV)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Theme.Colors.surfaceRaised))
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
        }
        .buttonStyle(PressDimButtonStyle())
        .accessibilityLabel(item.artist.map { "Play \(item.title) by \($0)" } ?? "Play \(item.title)")
    }
}

private struct VolumeRow: View {
    let volume: SystemVolume
    @State private var dragLevel: Double?

    var body: some View {
        let level = dragLevel ?? Double(volume.volume)
        HStack(spacing: Theme.Spacing.md) {
            Image(systemName: level > 0 ? "speaker.wave.1.fill" : "speaker.slash.fill")
                .font(Theme.Fonts.small)
                .foregroundStyle(Theme.Colors.textTertiary)
                .accessibilityHidden(true)
            ScrubBar(
                fraction: level,
                height: Theme.Size.mediaProgressHome,
                fill: Theme.Colors.textSecondary,
                label: "Output volume",
                valueDescription: level.formatted(.percent.precision(.fractionLength(0))),
                onChanged: { value in
                    dragLevel = value
                    volume.set(Float(value))
                },
                onEnded: { value in
                    volume.set(Float(value))
                    dragLevel = nil
                }
            )
        }
    }
}

private struct MediaEmptyState: View {
    let controller: MediaController

    var body: some View {
        let players = MediaSourceKind.allCases.filter { $0 != .browser && $0 != .web && controller.runningSources.contains($0) }
        Card {
            PlaceholderContent(icon: "music.note", title: "Nothing playing",
                               detail: "Play something in Spotify, Music or a browser")
                .overlay(alignment: .bottom) {
                    HStack(spacing: Theme.Spacing.sm) {
                        ForEach(players, id: \.self) { kind in
                            Button("Play in \(kind.displayName)") { controller.select(kind) }
                                .buttonStyle(PeekButtonStyle())
                        }
                    }
                }
        }
    }
}

private struct PressDimButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.75 : 1)
    }
}
