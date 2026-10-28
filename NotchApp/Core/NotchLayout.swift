import CoreGraphics

/// The visible notch mode. Drives the shape size and which content is drawn.
enum NotchMode: Equatable, Sendable {
    /// Hardware notch, or ears when a live activity is showing.
    case closed
    /// Hover preview: a compact strip with the current activity's controls (or the time).
    case peek
    case dragTarget
    case expanded
}

/// Pure size math for the notch shape in each mode. Unit-tested.
enum NotchLayout {
    /// Size of the black shape for a mode.
    /// - Parameter activityWidth: width requested by the current live activity, if any.
    static func shapeSize(mode: NotchMode, notchSize: CGSize, activityWidth: CGFloat?) -> CGSize {
        switch mode {
        case .closed:
            // Ears never make the shape narrower than the hardware notch.
            CGSize(width: max(activityWidth ?? 0, notchSize.width), height: notchSize.height)
        case .peek:
            // Never narrower than the ears it grows out of.
            CGSize(width: max(Theme.Size.peekWidth, activityWidth ?? 0, notchSize.width),
                   height: max(Theme.Size.peekHeight, notchSize.height))
        case .dragTarget:
            CGSize(width: max(Theme.Size.dragTargetWidth, notchSize.width), height: Theme.Size.dragTargetHeight)
        case .expanded:
            CGSize(width: max(Theme.Size.panelWidth, notchSize.width), height: expandedHeight(notchSize: notchSize))
        }
    }

    /// Header (at least as tall as the notch) + gap + page + bottom padding (≈500 pt).
    static func expandedHeight(notchSize: CGSize) -> CGFloat {
        headerHeight(notchSize: notchSize) + Theme.Spacing.md + Theme.Size.pageHeight + Theme.Size.panelPaddingBottom
    }

    static func headerHeight(notchSize: CGSize) -> CGFloat {
        max(Theme.Size.headerHeight, notchSize.height)
    }

    /// - Parameter closedRadius: the closed notch's radius (Settings › Notch alignment).
    static func bottomRadius(mode: NotchMode, closedRadius: CGFloat = Theme.Radius.notchClosedBottom) -> CGFloat {
        switch mode {
        case .closed: closedRadius
        case .peek: Theme.Radius.peekBottom
        case .dragTarget: Theme.Radius.dragTargetBottom
        case .expanded: Theme.Radius.panelBottom
        }
    }

    /// Width of each tab area beside the camera housing in the expanded header.
    static func headerSideWidth(notchWidth: CGFloat) -> CGFloat {
        max(0, (Theme.Size.panelWidth - 2 * Theme.Size.panelPaddingSides - notchWidth) / 2)
    }
}
