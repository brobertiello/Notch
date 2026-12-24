import CoreGraphics

/// Which displays get a notch panel, and what to offer when none does. Pure (unit-tested).
enum NotchPlacement {
    struct Display: Equatable, Sendable {
        let id: CGDirectDisplayID
        let hasHardwareNotch: Bool
    }

    /// What the menu bar item's first entry does.
    enum MenuAction: Equatable, Sendable {
        case open
        case showOnThisDisplay

        var title: String {
            switch self {
            case .open: "Open Notch"
            case .showOnThisDisplay: "Show Notch on This Display"
            }
        }
    }

    /// Every display with a hardware notch; with "Show on external displays", every display
    /// (the others get a virtual notch). In the order given.
    static func displays(_ displays: [Display], showOnExternalDisplays: Bool) -> [CGDirectDisplayID] {
        displays.filter { $0.hasHardwareNotch || showOnExternalDisplays }.map(\.id)
    }

    /// With no panel anywhere (a Mac without a notch, or a MacBook with its lid closed, while
    /// "Show on external displays" is off) there is nothing to open: the menu offers to turn
    /// that setting on instead of doing nothing.
    static func menuAction(panelCount: Int) -> MenuAction {
        panelCount > 0 ? .open : .showOnThisDisplay
    }
}
