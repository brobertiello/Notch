import Foundation

/// Stable identifiers for every page in the panel. Raw values are persisted in settings.
enum ModuleID: String, CaseIterable, Codable, Sendable {
    /// `settings` is the Settings window (the gear), not a page in the panel.
    case home, media, shelf, tools, agents, web, mirror, system, settings

    /// Home and Settings are fixed pages, not toggleable modules.
    var isFixedPage: Bool { self == .home || self == .settings }
}

/// Which side of the camera housing a module's tab sits on.
enum TabSide: Sendable {
    case left, right, none
}
