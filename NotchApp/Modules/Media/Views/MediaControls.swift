import AppKit
import SwiftUI

/// Re-renders `content` once a second while playing (only while on screen); paused content
/// is static because `NowPlaying.elapsed(at:)` doesn't advance then.
struct PlaybackClock<Content: View>: View {
    let isPlaying: Bool
    @ViewBuilder let content: (Date) -> Content

    var body: some View {
        if isPlaying {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                content(context.date)
            }
        } else {
            content(.now)
        }
    }
}

/// Display-only progress capsule.
struct ProgressLine: View {
    let fraction: Double
    let height: CGFloat
    var fill: Color = Theme.Colors.textPrimary

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.Colors.track)
                Capsule().fill(fill).frame(width: proxy.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Draggable progress capsule with a touch-target-tall hit area that doesn't take layout space.
struct ScrubBar: View {
    let fraction: Double
    let height: CGFloat
    var fill: Color = Theme.Colors.textPrimary
    let label: String
    let valueDescription: String
    var step = 0.05
    let onChanged: (Double) -> Void
    let onEnded: (Double) -> Void

    var body: some View {
        GeometryReader { proxy in
            ProgressLine(fraction: fraction, height: height, fill: fill)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { onChanged(Self.fraction(at: $0.location.x, width: proxy.size.width)) }
                        .onEnded { onEnded(Self.fraction(at: $0.location.x, width: proxy.size.width)) }
                )
        }
        .frame(height: Theme.Size.minTouchTarget)
        .padding(.vertical, -(Theme.Size.minTouchTarget - height) / 2)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(valueDescription)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onEnded(min(1, fraction + step))
            case .decrement: onEnded(max(0, fraction - step))
            @unknown default: break
            }
        }
    }

    private static func fraction(at x: CGFloat, width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return min(max(Double(x / width), 0), 1)
    }
}

/// "1:23" … "-2:10" under a progress bar.
struct PlaybackTimes: View {
    let nowPlaying: NowPlaying
    let date: Date
    var fontSize = Theme.FontSize.caption
    /// Overrides the elapsed time while scrubbing.
    var elapsedOverride: TimeInterval?

    var body: some View {
        let elapsed = elapsedOverride ?? nowPlaying.elapsed(at: date) ?? 0
        let remaining = nowPlaying.duration.map { max(0, $0 - elapsed) }
        HStack {
            Text(MediaTimeFormat.string(elapsed))
            Spacer(minLength: 0)
            if let remaining { Text("-" + MediaTimeFormat.string(remaining)) }
        }
        .font(Theme.Fonts.mono(fontSize))
        .monospacedDigit()
        .foregroundStyle(Theme.Colors.textTertiary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(remaining.map { "\(MediaTimeFormat.string(elapsed)) elapsed, \(MediaTimeFormat.string($0)) remaining" }
            ?? "\(MediaTimeFormat.string(elapsed)) elapsed")
    }
}

/// Previous / play-pause / next. Compact for the Home card, large for the Media page.
struct TransportControls: View {
    let controller: MediaController
    var large = false

    var body: some View {
        let side = large ? Theme.Size.mediaTransportButtonLarge : Theme.Size.iconButton
        let play = large ? Theme.Size.mediaPlayButtonLarge : Theme.Size.mediaPlayButton
        let glyph = large ? Theme.Size.mediaTransportGlyphLarge : Theme.FontSize.title

        let inApp = controller.isInApp
        HStack(spacing: large ? Theme.Spacing.lg : Theme.Spacing.sm) {
            Button { controller.previous() } label: { Image(systemName: inApp ? "gobackward.10" : "backward.fill") }
                .buttonStyle(TransportButtonStyle(diameter: side, glyph: glyph))
                .accessibilityLabel(inApp ? "Back 10 seconds" : "Previous track")
            Button { controller.togglePlayPause() } label: {
                Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
            }
            .buttonStyle(TransportButtonStyle(diameter: play, glyph: glyph, prominent: true))
            .accessibilityLabel(controller.isPlaying ? "Pause" : "Play")
            Button { controller.next() } label: { Image(systemName: inApp ? "goforward.10" : "forward.fill") }
                .buttonStyle(TransportButtonStyle(diameter: side, glyph: glyph))
                .accessibilityLabel(inApp ? "Forward 10 seconds" : "Next track")
        }
    }
}

/// Round transport button; `prominent` = light disc with dark glyph (play/pause).
struct TransportButtonStyle: ButtonStyle {
    let diameter: CGFloat
    let glyph: CGFloat
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Fonts.ui(glyph, weight: .semibold))
            .foregroundStyle(prominent ? Theme.Colors.textOnAccent : Theme.Colors.textPrimary)
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(background(pressed: configuration.isPressed)))
            .opacity(prominent && configuration.isPressed ? 0.75 : 1)
            .contentShape(Circle())
    }

    private func background(pressed: Bool) -> Color {
        if prominent { return Theme.Colors.textPrimary }
        return pressed ? Theme.Colors.chip : .clear
    }
}

extension NowPlaying {
    /// "Spotify" / "Apple Music" / "Browser", else the player app's name.
    var sourceName: String {
        if let source { return source.displayName }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return url.deletingPathExtension().lastPathComponent
        }
        return bundleID
    }
}
