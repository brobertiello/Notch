import Foundation

/// Lets modules ask the window layer to open or close the panel without depending on it
/// (e.g. the clipboard shortcut opens the Tools tab; a paste closes the panel). `ScreenManager`
/// listens and acts on the active screen's panel.
@MainActor
enum NotchCommands {
    static let openTab = Notification.Name("NotchCommands.openTab")
    static let close = Notification.Name("NotchCommands.close")
    static let settingsWindow = Notification.Name("NotchCommands.settingsWindow")
    /// A page shortcut (⌘F, ⌘+, …) for the visible page; `object` is the `PageCommand`.
    static let page = Notification.Name("NotchCommands.page")

    /// `module`: open the window on that module's pane.
    static func openSettingsWindow(module: ModuleID? = nil) {
        NotificationCenter.default.post(name: settingsWindow, object: nil,
                                        userInfo: module.map { ["module": $0.rawValue] })
    }

    static func open(_ tab: ModuleID) {
        NotificationCenter.default.post(name: openTab, object: nil, userInfo: ["tab": tab.rawValue])
    }

    static func closePanel() {
        NotificationCenter.default.post(name: close, object: nil)
    }
}

/// Shortcuts the panel registers while open and hands to the visible page (the Web page uses
/// them; other pages ignore them).
enum PageCommand: Sendable {
    case find, findNext, findPrevious, zoomIn, zoomOut, actualSize
    /// List and grid navigation on the Shelf and Tools pages (registered only while one of them shows).
    case moveLeft, moveRight, moveUp, moveDown
    /// Return; ⌥Return; Space; Delete; P.
    case activate, alternate, preview, delete, pin
}
