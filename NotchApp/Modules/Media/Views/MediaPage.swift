import AVKit
import SwiftUI

/// Media tab. Compact by default (C): a player card — art, title and controls over a progress
/// bar, the waveform and the player / output / volume row beside it — over Recently played tiles.
/// Clicking the artwork switches to the large layout (D): the art in its own card, the details
/// beside it with a scrolling list. Every element moves to its new frame on the notch's spring.
struct MediaPage: View {
    let controller: MediaController
    let volume: SystemVolume

    /// Remembered across launches. The view animates from `large` (state): a change made straight
    /// to an `@AppStorage` value isn't reliably animated, so the stored value only follows it.
    @AppStorage("mediaLargeArtwork") private var storedLarge = false
    @State private var large = UserDefaults.standard.bool(forKey: "mediaLargeArtwork")

    var body: some View {
        Group {
            if let nowPlaying = controller.nowPlaying {
                GeometryReader { proxy in
                    MediaPlayerLayout(controller: controller, volume: volume, nowPlaying: nowPlaying,
                                      layout: large ? .large(in: proxy.size) : .compact(in: proxy.size), large: large) {
                        withAnimation(Theme.Motion.expand) { large.toggle() }
                        storedLarge = large
                    }
                }
            } else {
                MediaEmptyState(controller: controller)
            }
        }
        .onAppear { controller.refreshUpNext() }
        // Changed elsewhere (the debug control): follow it with the same motion.
        .onChange(of: storedLarge) { _, value in
            guard value != large else { return }
            withAnimation(Theme.Motion.expand) { large = value }
        }
        .onChange(of: controller.nowPlaying?.trackKey) { controller.refreshUpNext() }
    }
}

private struct MediaPlayerLayout: View {
    let controller: MediaController
    let volume: SystemVolume
    let nowPlaying: NowPlaying
    let layout: MediaLayout
    let large: Bool
    let toggleSize: () -> Void
    @AppStorage("mediaListTab") private var listTab = MediaListKind.recent

    var body: some View {
        let card = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        ZStack(alignment: .topLeading) {
            card.fill(Theme.Colors.surface).placed(layout.card1)
            card.fill(Theme.Colors.surface).placed(layout.card2)

            Button(action: toggleSize) {
                ArtworkView(image: controller.artwork, size: layout.art.width,
                            cornerRadius: large ? Theme.Radius.albumArtLarge : Theme.Radius.albumArt)
            }
            .buttonStyle(.plain)
            .placed(layout.art)
            .help(large ? "Show the compact player" : "Show the large artwork")
            .accessibilityLabel(large ? "Show the compact player" : "Show the large artwork")

            VStack(alignment: .leading, spacing: 1) {
                Text(nowPlaying.title)
                    .font(Theme.Fonts.ui(Theme.FontSize.headline - 2, weight: .bold))
                if let artist = nowPlaying.artist {
                    Text([artist, nowPlaying.album].compactMap { $0 }.joined(separator: " · "))
                        .font(Theme.Fonts.body)
                        .foregroundStyle(Theme.Colors.textSecondary)
                }
            }
            .lineLimit(1)
            .placed(layout.title)

            MediaTransportRow(controller: controller)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .placed(layout.transport)

            MediaProgress(controller: controller, nowPlaying: nowPlaying)
                .placed(layout.progress)

            GeometryReader { proxy in
                let bar = Theme.Size.mediaWaveformEarBar, gap = Theme.Size.mediaWaveformEarGap
                WaveformView(barCount: max(4, Int((proxy.size.width + gap) / (bar + gap))), color: Theme.Colors.statusDone,
                             maxHeight: proxy.size.height, barWidth: bar, spacing: gap, isPlaying: nowPlaying.isPlaying)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            .placed(layout.wave)
            .accessibilityHidden(true)

            MediaOutputRow(controller: controller, volume: volume)
                .placed(layout.controls)
                .zIndex(2)

            HStack(spacing: Theme.Spacing.lg) {
                MediaListTab(title: "Recently played", selected: listTab != .lyrics) { listTab = .recent }
                MediaListTab(title: "Lyrics", selected: listTab == .lyrics) { listTab = .lyrics }
            }
            .font(Theme.Fonts.ui(Theme.FontSize.body))
            .placed(layout.recentHeader)
            .opacity(large ? 0 : 1)
            .allowsHitTesting(!large)
            Group {
                // Only the visible layout's lyrics view exists, so nothing is looked up for a hidden one.
                if listTab == .lyrics, !large {
                    MediaLyricsView(service: controller.lyrics, nowPlaying: nowPlaying, compact: true)
                } else {
                    MediaRecentTiles(tracks: Array(controller.recentlyPlayed.prefix(Int(Theme.Size.mediaRecentTileColumns))))
                }
            }
            .placed(layout.recentTiles)
            .opacity(large ? 0 : 1)
            .allowsHitTesting(!large)

            MediaRecentList(controller: controller, nowPlaying: nowPlaying, isVisible: large, tab: $listTab)
                .placed(layout.recentList)
                .opacity(large ? 1 : 0)
                .allowsHitTesting(large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private extension View {
    /// Puts the view at `rect` in a top-leading ZStack.
    func placed(_ rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height, alignment: .topLeading)
            .offset(x: rect.minX, y: rect.minY)
    }
}

/// Previous / play-pause / next (±10 s for the Web page), sized for the page.
private struct MediaTransportRow: View {
    let controller: MediaController

    var body: some View {
        let inApp = controller.isInApp
        HStack(spacing: Theme.Spacing.sm) {
            Button { controller.previous() } label: { Image(systemName: inApp ? "gobackward.10" : "backward.fill") }
                .buttonStyle(TransportButtonStyle(diameter: Theme.Size.mediaTransportCompact, glyph: Theme.FontSize.section))
                .accessibilityLabel(inApp ? "Back 10 seconds" : "Previous track")
            Button { controller.togglePlayPause() } label: { Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill") }
                .buttonStyle(TransportButtonStyle(diameter: Theme.Size.mediaPlayCompact, glyph: Theme.FontSize.section, prominent: true))
                .accessibilityLabel(controller.isPlaying ? "Pause" : "Play")
            Button { controller.next() } label: { Image(systemName: inApp ? "goforward.10" : "forward.fill") }
                .buttonStyle(TransportButtonStyle(diameter: Theme.Size.mediaTransportCompact, glyph: Theme.FontSize.section))
                .accessibilityLabel(inApp ? "Forward 10 seconds" : "Next track")
        }
    }
}

/// Scrubber with elapsed / remaining; seeks on release.
private struct MediaProgress: View {
    let controller: MediaController
    let nowPlaying: NowPlaying
    @State private var dragFraction: Double?

    var body: some View {
        PlaybackClock(isPlaying: nowPlaying.isPlaying) { date in
            VStack(spacing: Theme.Spacing.xs) {
                if let duration = nowPlaying.duration, duration > 0 {
                    let fraction = dragFraction ?? nowPlaying.progress(at: date) ?? 0
                    ScrubBar(fraction: fraction, height: Theme.Size.mediaProgressPage, label: "Playback position",
                             valueDescription: "\(MediaTimeFormat.string(fraction * duration)) of \(MediaTimeFormat.string(duration))",
                             onChanged: { dragFraction = $0 },
                             onEnded: { value in
                                 dragFraction = nil
                                 controller.seek(to: value * duration)
                             })
                } else {
                    ProgressLine(fraction: 0, height: Theme.Size.mediaProgressPage)
                }
                PlaybackTimes(nowPlaying: nowPlaying, date: date,
                              elapsedOverride: dragFraction.flatMap { fraction in nowPlaying.duration.map { fraction * $0 } })
            }
        }
    }
}

/// The player menu (♫ ▾), mute and Picture in Picture for the Web page, the output menu with
/// AirPlay, and the volume.
private struct MediaOutputRow: View {
    let controller: MediaController
    let volume: SystemVolume

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Menu {
                ForEach(MediaSourceKind.allCases.filter { $0 != .browser && ($0 != .web || controller.isInApp) }, id: \.self) { kind in
                    Button {
                        controller.select(kind)
                    } label: {
                        if controller.nowPlaying?.source == kind { Label(kind.displayName, systemImage: "checkmark") } else { Text(kind.displayName) }
                    }
                    .disabled(kind == .web || (!controller.runningSources.contains(kind) && controller.nowPlaying?.source != kind))
                }
            } label: {
                MediaChipFace { HStack(spacing: 3) { Image(systemName: "music.note"); Image(systemName: "chevron.down").font(Theme.Fonts.ui(Theme.FontSize.micro - 2, weight: .bold)) } }
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Player: \(controller.nowPlaying?.sourceName ?? "none")")
            .accessibilityLabel("Player, \(controller.nowPlaying?.sourceName ?? "none")")

            if let inApp = controller.inAppState {
                Button { controller.toggleMute() } label: { MediaChipFace { Image(systemName: inApp.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill") } }
                    .buttonStyle(.plain)
                    .accessibilityLabel(inApp.isMuted ? "Unmute" : "Mute")
                if inApp.hasVideo {
                    Button { controller.togglePictureInPicture() } label: { MediaChipFace { Image(systemName: inApp.isPictureInPicture ? "pip.exit" : "pip.enter") } }
                        .buttonStyle(.plain)
                        .accessibilityLabel(inApp.isPictureInPicture ? "Back from Picture in Picture" : "Picture in Picture")
                }
            }

            Menu {
                ForEach(volume.outputs) { output in
                    Button { volume.selectOutput(output.id) } label: {
                        if output.id == volume.currentOutputID { Label(output.name, systemImage: "checkmark") } else { Text(output.name) }
                    }
                }
            } label: {
                MediaChipFace {
                    HStack(spacing: Theme.Spacing.xs) {
                        Image(systemName: "hifispeaker")
                        Text(volume.currentOutputName).lineLimit(1)
                    }
                }
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .frame(maxWidth: Theme.Size.mediaLargeArtColumn / 3)
            .fixedSize(horizontal: false, vertical: true)
            .help("Sound output")
            .accessibilityLabel("Sound output, \(volume.currentOutputName)")

            AirPlayButton()
                .frame(width: Theme.Size.mediaControlsHeight, height: Theme.Size.mediaControlsHeight)
                .help("AirPlay")

            if volume.isAvailable {
                MediaVolumeSlider(volume: volume)
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(maxHeight: .infinity)
    }
}

private struct MediaChipFace<Label: View>: View {
    @ViewBuilder let label: Label

    var body: some View {
        label
            .font(Theme.Fonts.caption)
            .foregroundStyle(Theme.Colors.textPrimary)
            .padding(.horizontal, Theme.Spacing.sm + 2)
            .frame(height: Theme.Size.mediaControlsHeight)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(Theme.Colors.chip))
            .contentShape(Rectangle())
    }
}

/// The system AirPlay picker.
private struct AirPlayButton: NSViewRepresentable {
    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.isRoutePickerButtonBordered = false
        view.setRoutePickerButtonColor(NSColor(Theme.Colors.textSecondary), for: .normal)
        view.setRoutePickerButtonColor(NSColor(Theme.Colors.textPrimary), for: .active)
        return view
    }

    func updateNSView(_ view: AVRoutePickerView, context: Context) {}
}

private struct MediaVolumeSlider: View {
    let volume: SystemVolume
    @State private var dragLevel: Double?

    var body: some View {
        let level = dragLevel ?? Double(volume.volume)
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: level > 0 ? "speaker.wave.1.fill" : "speaker.slash.fill")
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.textTertiary)
                .accessibilityHidden(true)
            ScrubBar(fraction: level, height: Theme.Size.mediaProgressHome, fill: Theme.Colors.textSecondary,
                     label: "Output volume", valueDescription: level.formatted(.percent.precision(.fractionLength(0))),
                     onChanged: { value in
                         dragLevel = value
                         volume.set(Float(value))
                     },
                     onEnded: { value in
                         volume.set(Float(value))
                         dragLevel = nil
                     })
        }
    }
}

/// Compact layout: the latest tracks as large art tiles.
private struct MediaRecentTiles: View {
    let tracks: [PlayedTrack]

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: Theme.Spacing.lg, alignment: .top),
                            count: Int(Theme.Size.mediaRecentTileColumns))
        if tracks.isEmpty {
            Text("Tracks you play show up here")
                .font(Theme.Fonts.small)
                .foregroundStyle(Theme.Colors.textTertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            LazyVGrid(columns: columns, spacing: Theme.Spacing.lg) {
                ForEach(tracks) { track in
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        MediaTrackArt(track: track, cornerRadius: Theme.Radius.innerCard)
                            .aspectRatio(1, contentMode: .fit)
                        Text(track.title)
                            .font(Theme.Fonts.ui(Theme.FontSize.caption, weight: .semibold))
                            .lineLimit(1)
                        Text(MediaRecentText.detail(track))
                            .font(Theme.Fonts.ui(Theme.FontSize.micro))
                            .foregroundStyle(Theme.Colors.textTertiary)
                            .lineLimit(1)
                    }
                    .help([track.title, track.artist].compactMap { $0 }.joined(separator: " — "))
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// Which list the Media page shows under the player (remembered).
enum MediaListKind: String {
    case recent, upNext, lyrics
}

private struct MediaListTab: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .fontWeight(selected ? .semibold : .regular)
            .foregroundStyle(selected ? Theme.Colors.textPrimary : Theme.Colors.textTertiary)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Large layout: Recently played, Up next (for Music) or Lyrics, four rows at a time.
private struct MediaRecentList: View {
    let controller: MediaController
    let nowPlaying: NowPlaying
    /// The large layout is showing (lyrics are only looked up then).
    let isVisible: Bool
    @Binding var tab: MediaListKind

    var body: some View {
        let upNext = tab == .upNext && controller.upNextAvailable
        VStack(alignment: .leading, spacing: MediaLayout.listRowGap) {
            HStack(spacing: Theme.Spacing.lg) {
                MediaListTab(title: "Recently played", selected: tab == .recent || (tab == .upNext && !upNext)) { tab = .recent }
                if controller.upNextAvailable { MediaListTab(title: "Up next", selected: upNext) { tab = .upNext } }
                MediaListTab(title: "Lyrics", selected: tab == .lyrics) { tab = .lyrics }
            }
            .font(Theme.Fonts.ui(Theme.FontSize.small))
            .frame(height: MediaLayout.headerHeight)
            if tab == .lyrics {
                if isVisible {
                    MediaLyricsView(service: controller.lyrics, nowPlaying: nowPlaying, compact: false)
                } else {
                    Spacer()
                }
            } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: MediaLayout.listRowGap) {
                    if upNext {
                        ForEach(controller.upNext) { item in
                            Button { controller.play(item) } label: {
                                row(art: AnyView(RoundedRectangle(cornerRadius: Theme.Radius.albumArtSmall).fill(Theme.Colors.chip)),
                                    title: item.title, detail: item.artist ?? "", trailing: "")
                            }
                            .buttonStyle(.plain)
                        }
                    } else if controller.recentlyPlayed.isEmpty {
                        Text("Tracks you play show up here")
                            .font(Theme.Fonts.small)
                            .foregroundStyle(Theme.Colors.textTertiary)
                    } else {
                        ForEach(controller.recentlyPlayed) { track in
                            row(art: AnyView(MediaTrackArt(track: track, cornerRadius: Theme.Radius.albumArtSmall)),
                                title: track.title, detail: track.artist ?? track.source, trailing: MediaRecentText.ago(track.playedAt))
                        }
                    }
                }
            }
            }
        }
    }

    private func row(art: AnyView, title: String, detail: String, trailing: String) -> some View {
        HStack(spacing: Theme.Spacing.md) {
            art.frame(width: Theme.Size.mediaRecentRowArt, height: Theme.Size.mediaRecentRowArt)
            (Text(title).fontWeight(.semibold) + Text(detail.isEmpty ? "" : " · \(detail)").foregroundColor(Theme.Colors.textTertiary))
                .font(Theme.Fonts.small)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !trailing.isEmpty {
                Text(trailing)
                    .font(Theme.Fonts.mono(Theme.FontSize.micro))
                    .foregroundStyle(Theme.Colors.textTertiary)
            }
        }
        .frame(height: Theme.Size.mediaRecentRowArt)
    }
}

private struct MediaTrackArt: View {
    let track: PlayedTrack
    let cornerRadius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Group {
            if let data = track.artwork, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            } else {
                shape.fill(Theme.Colors.chip)
                    .overlay(Image(systemName: "music.note").foregroundStyle(Theme.Colors.textQuaternary))
            }
        }
        .clipShape(shape)
        .accessibilityHidden(true)
    }
}

/// "4m ago" style labels for Recently played. Pure — tested.
enum MediaRecentText {
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(Int(seconds / 60))m"
        case ..<86_400: return "\(Int(seconds / 3600))h"
        default: return "\(Int(seconds / 86_400))d"
        }
    }

    static func detail(_ track: PlayedTrack, now: Date = Date()) -> String {
        let when = ago(track.playedAt, now: now)
        return when == "now" ? (track.artist ?? track.source) : "\(when) ago"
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
