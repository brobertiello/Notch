import Foundation
import Observation

/// Per-screen UI state. Mode and the displayed activity are only changed by the
/// `NotchWindowController`, which resizes the window around each change; views request
/// changes through `open`/`close`/`select`.
@MainActor
@Observable
final class NotchViewModel {
    private(set) var mode: NotchMode = .closed
    private(set) var activity: LiveActivity?
    var selectedTab: ModuleID = .home
    /// Drop zone under the cursor while a file drag is over the drag target.
    var dragZone: DropZone?
    /// The zones offered for the current drag, left to right.
    var dragZones: [DropZone] = [.keepOnShelf, .airDrop]
    private(set) var geometry: NotchGeometry

    let registry: ModuleRegistry
    let settings: SettingsStore

    @ObservationIgnored var onOpen: (() -> Void)?
    @ObservationIgnored var onClose: (() -> Void)?
    @ObservationIgnored var onNotchClick: (() -> Void)?
    /// The shape's size as drawn, every animation frame (see `PresentedShape`).
    @ObservationIgnored var onPresentedSize: ((CGSize) -> Void)?

    init(geometry: NotchGeometry, registry: ModuleRegistry, settings: SettingsStore) {
        self.geometry = geometry
        self.registry = registry
        self.settings = settings
    }

    /// Falls back to Home when the selected module has been disabled (Settings is a window, never a page).
    var visibleTab: ModuleID { registry.isEnabled(selectedTab) && selectedTab != .settings ? selectedTab : .home }

    var shapeSize: CGSize {
        NotchLayout.shapeSize(mode: mode, notchSize: geometry.notchSize, activityWidth: activity?.width)
    }

    func open() { onOpen?() }
    func close() { onClose?() }
    /// A click on the notch itself while the panel is open.
    func notchClicked() { onNotchClick?() }

    func select(_ tab: ModuleID) {
        selectedTab = tab
    }

    // MARK: Controller-only setters

    func apply(mode: NotchMode, activity: LiveActivity?) {
        self.mode = mode
        self.activity = activity
    }

    func update(geometry: NotchGeometry) {
        self.geometry = geometry
    }
}
