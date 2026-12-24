import Foundation

/// Groups of global hot keys the open panel can take from the front app.
struct PanelKeys: OptionSet, Sendable {
    let rawValue: Int

    /// Arrows, Return, ⌥Return, Space, Delete and P: list and grid navigation.
    static let navigation = PanelKeys(rawValue: 1 << 0)
    /// ⌘F, ⌘G, ⇧⌘G, ⌘=, ⌘− and ⌘0: find and zoom.
    static let pageShortcuts = PanelKeys(rawValue: 1 << 1)
}

/// Decides which key groups the panel registers. Hot keys are global: whatever the panel
/// takes, the front app stops receiving, so each group is held only while it means something.
enum PanelKeyPolicy {
    /// Pages with a list or grid the navigation keys act on.
    private static let navigablePages: Set<ModuleID> = [.shelf, .tools]

    /// - Parameters:
    ///   - openedByHover: the panel opened under the pointer ("Open on hover"), not by a click
    ///     or shortcut: the user may still be typing in the front app, so plain keys stay there.
    ///   - isEditing: a field in the panel has keyboard focus and takes plain keys itself.
    static func keys(mode: NotchMode, openedByHover: Bool, isEditing: Bool, visibleTab: ModuleID) -> PanelKeys {
        guard mode == .expanded else { return [] }
        var keys: PanelKeys = []
        if navigablePages.contains(visibleTab), !openedByHover, !isEditing { keys.insert(.navigation) }
        if visibleTab == .web { keys.insert(.pageShortcuts) }
        return keys
    }
}
