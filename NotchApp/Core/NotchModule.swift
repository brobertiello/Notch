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
    /// What the tab shows beside its title: something playing, a timer running, an item count.
    /// Defaults to the accent dot while `needsAttention`.
    var tabIndicator: TabIndicator? { get }
    /// What the module is doing right now, for System › Notch (nil: nothing running).
    var activity: ModuleActivity? { get }
    /// Home grid columns the Home card spans (SPEC §2.2: Claude agents spans 2).
    var homeCardSpan: Int { get }

    func start()
    func stop()

    func pageView() -> AnyView
    func homeCard() -> AnyView?
    func settingsView() -> AnyView?
}

/// One line of System › Notch: what a module is doing, how busy that is, and a way to stop it.
struct ModuleActivity {
    enum Level { case active, background, idle }

    var detail: String
    var level: Level
    var action: (label: String, perform: @MainActor () -> Void)?
}

/// A tab's live status mark.
enum TabIndicator: Equatable {
    case dot(Color)
    case count(Int)
    case symbol(String)
}

extension NotchModule {
    var needsAttention: Bool { false }
    var tabIndicator: TabIndicator? { needsAttention ? .dot(Theme.Colors.statusNeedsYou) : nil }
    var activity: ModuleActivity? { nil }
    var homeCardSpan: Int { 1 }
    func homeCard() -> AnyView? { nil }
    func settingsView() -> AnyView? { nil }
}
