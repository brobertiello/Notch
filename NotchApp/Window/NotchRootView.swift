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
        .clipShape(shape)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .preferredColorScheme(.dark)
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
