import SwiftUI

/// The selected agent's lanes: its own work, each subagent, its Bash runs, with diamonds where
/// it asked for permission and a dot where it asked you something. Clicking a bar selects it
/// (the activity below narrows to that stretch); clicking it again clears the selection.
struct AgentTimelineView: View {
    let timeline: AgentTimeline
    @Binding var selection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: Theme.Size.agentsLaneLabelWidth)
                GeometryReader { proxy in
                    ForEach(timeline.ticks, id: \.self) { tick in
                        let x = proxy.size.width * timeline.fraction(tick)
                        // A tick too close to the right edge keeps its line but not its label.
                        if proxy.size.width - x >= Theme.Size.agentsTickLabelWidth {
                            Text(AgentText.clock(tick))
                                .font(Theme.Fonts.mono(Theme.FontSize.micro))
                                .foregroundStyle(Theme.Colors.textTertiary)
                                .fixedSize()
                                .offset(x: x + Theme.Spacing.xs)
                        }
                    }
                }
            }
            .frame(height: Theme.Size.agentsLaneHeight - Theme.Spacing.sm)
            ForEach(timeline.lanes) { lane in
                HStack(spacing: 0) {
                    Text((lane.isSubagent ? "↳ " : "") + lane.title)
                        .font(lane.isSubagent ? Theme.Fonts.caption : Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold))
                        .foregroundStyle(lane.isSubagent ? Theme.Colors.textTertiary : Theme.Colors.textPrimary)
                        .padding(.leading, lane.isSubagent ? Theme.Spacing.md : 0)
                        .lineLimit(1)
                        .frame(width: Theme.Size.agentsLaneLabelWidth, alignment: .leading)
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            // Tick lines.
                            ForEach(timeline.ticks, id: \.self) { tick in
                                Rectangle().fill(Theme.Colors.divider).frame(width: 1)
                                    .offset(x: proxy.size.width * timeline.fraction(tick))
                            }
                            ForEach(lane.segments) { segment in
                                bar(segment, lane: lane, width: proxy.size.width)
                            }
                            ForEach(Array(lane.markers.enumerated()), id: \.offset) { _, marker in
                                markerView(marker)
                                    .offset(x: proxy.size.width * timeline.fraction(marker.time) - Theme.Size.agentsMarkerSize / 2)
                                    .help(marker.label)
                            }
                        }
                        .frame(height: proxy.size.height)
                    }
                }
                .frame(height: Theme.Size.agentsLaneHeight)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(lane.title): \(lane.segments.count) spans")
            }
        }
    }

    private func bar(_ segment: AgentTimeline.Segment, lane: AgentTimeline.Lane, width: CGFloat) -> some View {
        let x = width * timeline.fraction(segment.start)
        let w = max(width * (timeline.fraction(segment.end) - timeline.fraction(segment.start)), Theme.Size.agentsBarHeight)
        let selected = selection == segment.id
        let height = lane.isSubagent ? Theme.Size.agentsSubBarHeight : Theme.Size.agentsBarHeight
        return Button {
            selection = selected ? nil : segment.id
        } label: {
            RoundedRectangle(cornerRadius: Theme.Radius.albumArtSmall / 2, style: .continuous)
                .fill(segment.tone == .working ? Theme.Colors.statusWorking : Theme.Colors.statusDone)
                .overlay {
                    if selected {
                        RoundedRectangle(cornerRadius: Theme.Radius.albumArtSmall / 2, style: .continuous)
                            .strokeBorder(Theme.Colors.textPrimary, lineWidth: 2)
                    }
                }
                .frame(width: w, height: height + (selected ? 4 : 0))
                .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .offset(x: x)
        .help(segment.label)
        .accessibilityLabel("\(lane.title), \(segment.label)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func markerView(_ marker: AgentTimeline.Marker) -> some View {
        let size = Theme.Size.agentsMarkerSize
        switch marker.kind {
        case .permission:
            RoundedRectangle(cornerRadius: 2).fill(Theme.Colors.statusNeedsYou)
                .frame(width: size * 0.8, height: size * 0.8).rotationEffect(.degrees(45))
                .frame(width: size, height: size)
        case .question:
            Circle().fill(Theme.Colors.statusAsked).frame(width: size, height: size)
                .overlay(Circle().strokeBorder(Theme.Colors.surface, lineWidth: 2))
        }
    }
}

/// The key under the timeline.
struct AgentTimelineLegend: View {
    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            item(Theme.Colors.statusWorking, "working")
            item(Theme.Colors.statusDone, "done")
            Label { Text("permission") } icon: {
                RoundedRectangle(cornerRadius: 1).fill(Theme.Colors.statusNeedsYou).frame(width: 6, height: 6).rotationEffect(.degrees(45))
            }
            Label { Text("question") } icon: { Circle().fill(Theme.Colors.statusAsked).frame(width: 7, height: 7) }
        }
        .labelStyle(.titleAndIcon)
        .font(Theme.Fonts.ui(Theme.FontSize.micro))
        .foregroundStyle(Theme.Colors.textTertiary)
        .accessibilityHidden(true)
    }

    private func item(_ color: Color, _ title: String) -> some View {
        Label { Text(title) } icon: { Capsule().fill(color).frame(width: 10, height: 4) }
    }
}
