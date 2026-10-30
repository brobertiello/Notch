import SwiftUI

/// Root of every notch panel: the animated black shape plus whatever the mode shows.
struct NotchRootView: View {
    let model: NotchViewModel

    var body: some View {
        let size = model.shapeSize
        let calibration = model.settings.notchCalibration
        let shape = NotchShape(bottomRadius: NotchLayout.bottomRadius(mode: model.mode, closedRadius: calibration.bottomRadius))

        ZStack(alignment: .top) {
            shape.fill(model.settings.highlightNotch ? Theme.Colors.accent : calibration.fill)

            switch model.mode {
            case .closed:
                // Drawn by `PresentedShape` instead, so the ears follow the shape's edges.
                EmptyView()
            case .peek:
                PeekView(model: model)
                    .transition(.opacity)
            case .dragTarget:
                DragTargetView(zones: model.dragZones, zone: model.dragZone, notchHeight: model.geometry.notchSize.height)
                    .transition(.opacity)
            case .expanded:
                ExpandedPanelView(model: model)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        // A new accent redraws everything that uses it.
        .id(model.settings.accent)
        .clipShape(shape)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .modifier(PresentedShape(size: size, report: { [model] in model.onPresentedSize?($0) }) { presented in
            if model.mode == .closed {
                ClosedNotchView(activity: model.activity, notchWidth: model.geometry.notchSize.width)
                    .frame(width: presented.width, height: size.height)
                    .contentShape(Rectangle())
                    .onTapGesture { model.open() }
                    .transition(.opacity)
            }
        })
        .preferredColorScheme(.dark)
    }
}

/// Follows the shape's in-flight size on every animation frame (SwiftUI re-runs an animatable
/// modifier's body with the interpolated value):
/// - reports it, so the window — the mouse's hitbox — can shrink with the shape instead of
///   waiting for the spring to settle;
/// - lays the closed ears out at that width on the panel's fixed canvas. Inside the shape they'd
///   be placed at their final offset from its moving left edge, so while closing the right ear
///   would slide in from the middle, out of the notch, instead of riding the right edge.
struct PresentedShape<Overlay: View>: ViewModifier, Animatable {
    var size: CGSize
    let report: (CGSize) -> Void
    @ViewBuilder let overlay: (CGSize) -> Overlay

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(size.width, size.height) }
        set { size = CGSize(width: newValue.first, height: newValue.second) }
    }

    func body(content: Content) -> some View {
        report(size)
        return content.overlay(alignment: .top) { overlay(size) }
    }
}

/// Closed notch: idle, or the current live activity split into ears around the camera.
struct ClosedNotchView: View {
    let activity: LiveActivity?
    let notchWidth: CGFloat

    var body: some View {
        if let activity {
            HStack(spacing: 0) {
                activity.leftEar.frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: notchWidth)
                activity.rightEar.frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, Theme.Spacing.lg)
            .frame(maxHeight: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(activity.kind.displayName)
        } else {
            Color.clear
                .accessibilityElement()
                .accessibilityLabel("Notch")
                .accessibilityAddTraits(.isButton)
        }
    }
}
