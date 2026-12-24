import AppKit

/// Menu-bar item: Open, Settings…, Quit (plus a Debug menu in debug builds). When no display
/// has a panel, Open becomes "Show Notch on This Display" (`NotchPlacement.menuAction`).
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menuAction: () -> NotchPlacement.MenuAction
    private let openAction: () -> Void
    private let showOnThisDisplayAction: () -> Void
    private let openSettingsAction: () -> Void
    private var openItem: NSMenuItem?
    #if DEBUG
    private let debugActivities: DebugActivities
    #endif

    init(menuAction: @escaping () -> NotchPlacement.MenuAction, open: @escaping () -> Void,
         showOnThisDisplay: @escaping () -> Void, openSettings: @escaping () -> Void, activityCenter: ActivityCenter) {
        self.menuAction = menuAction
        openAction = open
        showOnThisDisplayAction = showOnThisDisplay
        openSettingsAction = openSettings
        #if DEBUG
        debugActivities = DebugActivities(center: activityCenter)
        #endif
        super.init()

        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "menubar.rectangle", accessibilityDescription: "Notch")
        }

        let menu = NSMenu()
        menu.delegate = self
        let openItem = item(NotchPlacement.MenuAction.open.title, #selector(openNotch), key: " ", modifiers: .function)
        self.openItem = openItem
        menu.addItem(openItem)
        menu.addItem(item("Settings…", #selector(showSettings), key: ","))
        #if DEBUG
        menu.addItem(.separator())
        menu.addItem(debugMenuItem())
        #endif
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Notch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    private func item(_ title: String, _ action: Selector, key: String = "", modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        return item
    }

    /// The first entry says what it will do: open the panel, or put one on this display.
    func menuNeedsUpdate(_ menu: NSMenu) {
        openItem?.title = menuAction().title
    }

    @objc private func openNotch() {
        switch menuAction() {
        case .open: openAction()
        case .showOnThisDisplay: showOnThisDisplayAction()
        }
    }
    @objc private func showSettings() { openSettingsAction() }

    #if DEBUG
    private func debugMenuItem() -> NSMenuItem {
        let submenu = NSMenu()
        for kind in LiveActivity.Kind.allCases {
            let item = NSMenuItem(title: "Simulate: \(kind.displayName)", action: #selector(simulate(_:)), keyEquivalent: "")
            item.tag = kind.rawValue
            item.target = self
            submenu.addItem(item)
        }
        submenu.addItem(.separator())
        let clear = NSMenuItem(title: "Clear simulated activities", action: #selector(clearSimulated), keyEquivalent: "")
        clear.target = self
        submenu.addItem(clear)

        let root = NSMenuItem(title: "Debug", action: nil, keyEquivalent: "")
        root.submenu = submenu
        return root
    }

    @objc private func simulate(_ sender: NSMenuItem) {
        guard let kind = LiveActivity.Kind(rawValue: sender.tag) else { return }
        debugActivities.simulate(kind)
    }

    @objc private func clearSimulated() { debugActivities.clear() }
    #endif
}
