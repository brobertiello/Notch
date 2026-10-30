import SwiftUI

/// Temporary file tray (SPEC §2.2 Shelf): keeps files dropped on the notch, drag them back
/// out anywhere, AirDrop them. Also the drop target for the notch's drag-target state.
@MainActor
final class ShelfModule: NotchModule, FileDropHandling {
    let id = ModuleID.shelf
    let title = "Shelf"
    let icon = "tray"
    let summary = "Temporary file tray and AirDrop"
    let tabSide = TabSide.left

    let store: ShelfStore
    var tabIndicator: TabIndicator? { store.items.isEmpty ? nil : .count(store.items.count) }
    var activity: ModuleActivity? {
        ModuleActivity(detail: store.items.isEmpty ? "Empty" : "\(store.items.count) items · one wake-up at the next expiry", level: .idle)
    }

    /// UserDefaults key for the item lifetime in hours (settings UI arrives with M9).
    static let lifetimeHoursKey = "shelfLifetimeHours"

    init(store: ShelfStore? = nil) {
        let hours = UserDefaults.standard.object(forKey: Self.lifetimeHoursKey) as? Double ?? 24
        self.store = store ?? ShelfStore(directory: ShelfStore.defaultDirectory(), lifetime: max(1, hours) * 3600)
    }

    func start() { store.start() }

    /// Settings › Shelf: item lifetime in hours (saved; applies immediately).
    var lifetimeHours: Double {
        get { store.lifetime / 3600 }
        set {
            let hours = max(1, newValue)
            UserDefaults.standard.set(hours, forKey: Self.lifetimeHoursKey)
            store.lifetime = hours * 3600
        }
    }
    func stop() { store.stop() }

    func pageView() -> AnyView { AnyView(ShelfPage(store: store)) }
    func homeCard() -> AnyView? { AnyView(ShelfHomeCard(store: store)) }

    // MARK: FileDropHandling

    func keep(_ urls: [URL], moving: Bool) {
        store.add(urls, moving: moving)
    }

    /// Falls back to keeping the files when AirDrop is unavailable, so a drop is never lost.
    func airDrop(_ urls: [URL]) {
        guard !AirDrop.share(urls) else { return }
        store.add(urls)
        store.flash("AirDrop isn't available — kept on the Shelf")
    }

    func zip(_ urls: [URL]) { store.zipFiles(urls) }

    func convert(_ urls: [URL], to zone: DropZone) { store.convertFiles(urls, to: zone) }
}
