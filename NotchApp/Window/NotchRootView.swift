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
                ClosedNotchView(activity: model.activity, notchWidth: model.geometry.notchSize.width)
                    .contentShape(Rectangle())
                    .onTapGesture { model.open() }
                    .transition(.opacity)
            case .peek:
                PeekView(model: model)
                    .transition(.opacity)
            case .dragTarget:
                DragTargetView(zone: model.dragZone, notchHeight: model.geometry.notchSize.height)
                    .transition(.opacity)
            case .expanded:
                ExpandedPanelView(model: model)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .modifier(PresentedSizeReporter(size: size) { [model] in model.onPresentedSize?($0) })
        .clipShape(shape)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .preferredColorScheme(.dark)
    }
}

/// Reports the shape's in-flight size on every animation frame (SwiftUI re-runs an animatable
/// modifier's body with the interpolated value), so the window — the mouse's hitbox — can
/// shrink with the shape instead of waiting for the spring to settle.
struct PresentedSizeReporter: ViewModifier, Animatable {
    var size: CGSize
    let report: (CGSize) -> Void

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(size.width, size.height) }
        set { size = CGSize(width: newValue.first, height: newValue.second) }
    }

    func body(content: Content) -> some View {
        report(size)
        // Returning `content` unchanged lets SwiftUI skip this body entirely.
        return content.transformEffect(.identity)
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
