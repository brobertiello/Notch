#if DEBUG
import SwiftUI

/// Publishes sample live activities (Status menu → Debug) so the closed-notch ears and the
/// priority resolver can be checked before the real modules exist. Mirrors the
/// Ears.dc.html / Prototype.dc.html closed states.
@MainActor
final class DebugActivities {
    private let center: ActivityCenter

    init(center: ActivityCenter) {
        self.center = center
    }

    func simulate(_ kind: LiveActivity.Kind) {
        center.publish(activity(for: kind))
    }

    func clear() {
        LiveActivity.Kind.allCases.forEach { center.retract(id: id(for: $0)) }
    }

    private func id(for kind: LiveActivity.Kind) -> String { "debug.\(kind.rawValue)" }

    private func activity(for kind: LiveActivity.Kind) -> LiveActivity {
        let id = id(for: kind)
        switch kind {
        case .agentNeedsPermission:
            return LiveActivity(
                id: id, kind: kind, moduleID: .agents, width: Theme.Size.closedWidthAgentNeedsYou,
                leftEar: AnyView(HStack(spacing: 8) {
                    PulsingDot(color: Theme.Colors.statusNeedsYou)
                    Text("api-server").fontWeight(.semibold)
                }.font(Theme.Fonts.small)),
                rightEar: AnyView(HStack(spacing: 8) {
                    Text("npm test?").foregroundStyle(Theme.Colors.accentTextMuted)
                    Button("Allow") { [center] in center.retract(id: id) }
                        .buttonStyle(EarButtonStyle())
                }.font(Theme.Fonts.small)),
                peek: AnyView(HStack(spacing: Theme.Spacing.md) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        HStack(spacing: Theme.Spacing.sm) {
                            PulsingDot(color: Theme.Colors.statusNeedsYou)
                            Text("api-server").fontWeight(.semibold)
                            Text("· Terminal").foregroundStyle(Theme.Colors.textTertiary)
                        }
                        .font(Theme.Fonts.small)
                        Text("Bash  npm test").font(Theme.Fonts.mono(Theme.FontSize.small)).foregroundStyle(Theme.Colors.accentTextMuted)
                    }
                    Spacer(minLength: 0)
                    Button("Deny") { [center] in center.retract(id: id) }.buttonStyle(PeekButtonStyle())
                    Button("Allow") { [center] in center.retract(id: id) }.buttonStyle(PeekButtonStyle(prominent: true))
                })
            )
        case .agentDone:
            return LiveActivity(
                id: id, kind: kind, moduleID: .agents, expiresAt: Date().addingTimeInterval(Theme.Motion.agentDoneDisplay),
                width: Theme.Size.closedWidthAgentDone,
                leftEar: AnyView(HStack(spacing: 8) {
                    Image(systemName: "checkmark").fontWeight(.heavy).foregroundStyle(Theme.Colors.statusDone)
                    Text("api-server").fontWeight(.semibold)
                }.font(Theme.Fonts.small)),
                rightEar: AnyView(Text("Done · 6 files").font(Theme.Fonts.small).foregroundStyle(Theme.Colors.textSecondary)),
                peek: AnyView(HStack(spacing: Theme.Spacing.md) {
                    Image(systemName: "checkmark.circle.fill").font(Theme.Fonts.headline).foregroundStyle(Theme.Colors.statusDone)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("api-server finished").font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
                        Text("6 files changed · 2m").font(Theme.Fonts.small).foregroundStyle(Theme.Colors.textSecondary)
                    }
                    Spacer(minLength: 0)
                    Button("Jump to terminal") {}.buttonStyle(PeekButtonStyle())
                })
            )
        case .timer:
            return LiveActivity(
                id: id, kind: kind, moduleID: .tools, width: Theme.Size.closedWidthTimer,
                leftEar: AnyView(ZStack {
                    Circle().stroke(Theme.Colors.track, lineWidth: 3)
                    Circle().trim(from: 0, to: 0.63).stroke(Theme.Colors.pomodoro, lineWidth: 3).rotationEffect(.degrees(-90))
                }.frame(width: 15, height: 15)),
                rightEar: AnyView(Text("15:42").font(Theme.Fonts.mono(Theme.FontSize.body, weight: .semibold))
                    .foregroundStyle(Theme.Colors.pomodoroText)),
                peek: AnyView(HStack(spacing: Theme.Spacing.md) {
                    ZStack {
                        Circle().stroke(Theme.Colors.track, lineWidth: 4)
                        Circle().trim(from: 0, to: 0.63).stroke(Theme.Colors.pomodoro, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("FOCUS · 2 OF 4").font(Theme.Fonts.caption).foregroundStyle(Theme.Colors.textTertiary)
                        Text("15:42").font(Theme.Fonts.mono(Theme.FontSize.title, weight: .semibold)).foregroundStyle(Theme.Colors.pomodoroText)
                    }
                    Spacer(minLength: 0)
                    Button("Pause") {}.buttonStyle(PeekButtonStyle())
                    Button("Reset") {}.buttonStyle(PeekButtonStyle())
                })
            )
        case .meeting, .alert, .device:
            let notice: Notice = switch kind {
            case .meeting: Notice(icon: "video.fill", tint: Theme.Colors.statusWorking, title: "Design review",
                                  value: { _ in "in 4 min" }, detail: { _ in "10:30 – 11:00 · Zoom" },
                                  actions: [.init(label: "Join", prominent: true) {}])
            case .alert: Notice(icon: "battery.25percent", tint: Theme.Colors.statusFailed, title: "Low battery",
                                value: { _ in "10%" }, detail: { _ in "About 25 min left" }, level: 0.1)
            default: Notice(icon: "airpodspro", tint: Theme.Colors.statusDone, title: "AirPods Pro",
                            value: { _ in "L 80% · R 78%" }, detail: { _ in "Case 55%" })
            }
            return .notice(notice, id: id, kind: kind, moduleID: kind == .meeting ? .home : .system) { [center] in center.retract(id: id) }
        case .nowPlaying:
            return LiveActivity(
                id: id, kind: kind, moduleID: .media, width: Theme.Size.closedWidthMusic,
                leftEar: AnyView(RoundedRectangle(cornerRadius: Theme.Radius.albumArtSmall).fill(Theme.Colors.pomodoro)
                    .frame(width: 20, height: 20)),
                rightEar: AnyView(HStack(spacing: 2) {
                    ForEach([8, 14, 10, 16, 6], id: \.self) { h in
                        RoundedRectangle(cornerRadius: 2).fill(Theme.Colors.statusDone).frame(width: 3, height: CGFloat(h))
                    }
                }.frame(height: 16)),
                peek: AnyView(NowPlayingPeek())
            )
        }
    }
}

private struct NowPlayingPeek: View {
    @State private var playing = true

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            RoundedRectangle(cornerRadius: Theme.Radius.control).fill(Theme.Colors.pomodoro)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Night Drive").font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
                Text("Kavin Moss").font(Theme.Fonts.small).foregroundStyle(Theme.Colors.textSecondary)
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.Colors.track)
                        Capsule().fill(Theme.Colors.textPrimary).frame(width: proxy.size.width * 0.42)
                    }
                }
                .frame(height: 3)
                .padding(.top, Theme.Spacing.xs)
            }
            Button { } label: { Image(systemName: "backward.fill") }
                .buttonStyle(PeekIconButtonStyle()).accessibilityLabel("Previous")
            Button { playing.toggle() } label: { Image(systemName: playing ? "pause.fill" : "play.fill") }
                .buttonStyle(PeekIconButtonStyle()).accessibilityLabel(playing ? "Pause" : "Play")
            Button { } label: { Image(systemName: "forward.fill") }
                .buttonStyle(PeekIconButtonStyle()).accessibilityLabel("Next")
        }
    }
}

private struct PulsingDot: View {
    let color: Color
    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: Theme.Size.statusDot, height: Theme.Size.statusDot)
            .background(Circle().fill(color.opacity(0.25)).scaleEffect(pulse ? 1.9 : 1.2))
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
            }
            .accessibilityHidden(true)
    }
}

private struct EarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold))
            .foregroundStyle(Theme.Colors.textOnAccent)
            .padding(.vertical, 2)
            .padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.Colors.accent))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
#endif
