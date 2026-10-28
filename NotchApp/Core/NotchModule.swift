import SwiftUI

/// A self-contained feature: its own service, page, Home card and settings.
///
/// Enabled state is owned by `ModuleRegistry` (single source of truth, persisted in
/// `SettingsStore`), not by the module itself. The registry calls `start()` when a module
/// becomes enabled and `stop()` when it is disabled or the app quits; `stop()` must release
/// everything (timers, streams, camera, web view work, published activities).
///
/// Modules with state that views read (e.g. `needsAttention`, now-playing info) must be
/// `@Observable` so tabs, Home cards and pages update live.
@MainActor
protocol NotchModule: AnyObject {
    var id: ModuleID { get }
    var title: String { get }
    /// SF Symbol name.
    var icon: String { get }
    /// One-line description shown next to the module's switch in Settings.
    var summary: String { get }
    var tabSide: TabSide { get }
    /// Shows a small dot on the tab (e.g. Agents while a permission request is pending).
    var needsAttention: Bool { get }
    /// Relative width of the Home card within its row (1 = one column).
    var homeCardWeight: CGFloat { get }

    func start()
    func stop()

    func pageView() -> AnyView
    func homeCard() -> AnyView?
    func settingsView() -> AnyView?
}

extension NotchModule {
    var needsAttention: Bool { false }
    var homeCardWeight: CGFloat { 1 }
    func homeCard() -> AnyView? { nil }
    func settingsView() -> AnyView? { nil }
}
