import AppKit

/// Where the hardware notch sits on a screen. Pure value type: build it from raw numbers
/// in tests, or from an `NSScreen` at runtime with `from(_:)`.
///
/// All rects are in AppKit screen coordinates (origin bottom-left, y up).
struct NotchGeometry: Equatable, Sendable {
    /// Used on screens without a hardware notch (only when "Show on external displays" is on).
    static let virtualNotchSize = CGSize(width: 190, height: 32)

    let screenFrame: CGRect
    let hasHardwareNotch: Bool
    let notchSize: CGSize
    /// Horizontal center of the notch. Derived from the auxiliary areas, so it stays
    /// correct even if the notch is not exactly centered.
    let notchMidX: CGFloat

    /// - Parameters:
    ///   - safeAreaTop: `NSScreen.safeAreaInsets.top` (0 on screens without a notch).
    ///   - auxiliaryTopLeftWidth / auxiliaryTopRightWidth: widths of
    ///     `NSScreen.auxiliaryTopLeftArea` / `auxiliaryTopRightArea`; nil when unavailable.
    init(screenFrame: CGRect, safeAreaTop: CGFloat, auxiliaryTopLeftWidth: CGFloat?, auxiliaryTopRightWidth: CGFloat?) {
        self.screenFrame = screenFrame

        // safeTop == 0 or missing auxiliary areas → no notch. This also covers macOS's
        // "menu bar below the notch" mode, where the safe area collapses.
        if safeAreaTop > 0,
           let left = auxiliaryTopLeftWidth, let right = auxiliaryTopRightWidth,
           left > 0, right > 0 {
            let width = screenFrame.width - left - right
            if width > 0 {
                hasHardwareNotch = true
                notchSize = CGSize(width: width, height: safeAreaTop)
                notchMidX = screenFrame.minX + left + width / 2
                return
            }
        }
        hasHardwareNotch = false
        notchSize = Self.virtualNotchSize
        notchMidX = screenFrame.midX
    }

    private init(screenFrame: CGRect, hasHardwareNotch: Bool, notchSize: CGSize, notchMidX: CGFloat) {
        self.screenFrame = screenFrame
        self.hasHardwareNotch = hasHardwareNotch
        self.notchSize = notchSize
        self.notchMidX = notchMidX
    }

    /// The owner's alignment tweaks applied to a hardware notch (a virtual notch is left as is).
    /// Never smaller than half the measured size.
    func calibrated(_ calibration: NotchCalibration) -> NotchGeometry {
        guard hasHardwareNotch else { return self }
        let c = calibration.clamped()
        return NotchGeometry(
            screenFrame: screenFrame,
            hasHardwareNotch: true,
            notchSize: CGSize(width: max(notchSize.width + c.width, notchSize.width / 2),
                              height: max(notchSize.height + c.height, notchSize.height / 2)),
            notchMidX: notchMidX + c.offsetX
        )
    }

    @MainActor
    static func from(_ screen: NSScreen) -> NotchGeometry {
        NotchGeometry(
            screenFrame: screen.frame,
            safeAreaTop: screen.safeAreaInsets.top,
            auxiliaryTopLeftWidth: screen.auxiliaryTopLeftArea?.width,
            auxiliaryTopRightWidth: screen.auxiliaryTopRightArea?.width
        )
    }

    /// The hardware (or virtual) notch rect.
    var notchRect: CGRect { topCenteredRect(size: notchSize) }

    /// A rect of `size` whose top edge is flush with the screen top, centered on the notch.
    /// The x origin is clamped so the rect never leaves the screen.
    func topCenteredRect(size: CGSize) -> CGRect {
        var x = notchMidX - size.width / 2
        x = max(min(x, screenFrame.maxX - size.width), screenFrame.minX)
        return CGRect(x: x, y: screenFrame.maxY - size.height, width: size.width, height: size.height)
    }
}
