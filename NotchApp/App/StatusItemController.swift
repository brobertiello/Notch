import AppKit

/// Menu-bar item: Open, Settings…, Quit (plus a Debug menu in debug builds).
@MainActor
final class StatusItemController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let openAction: () -> Void
    private let openSettingsAction: () -> Void
    #if DEBUG
    private let debugActivities: DebugActivities
    #endif

    init(open: @escaping () -> Void, openSettings: @escaping () -> Void, activityCenter: ActivityCenter) {
        openAction = open
        openSettingsAction = openSettings
        #if DEBUG
        debugActivities = DebugActivities(center: activityCenter)
        #endif
        super.init()

        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "menubar.rectangle", accessibilityDescription: "Notch")
        }

        let menu = NSMenu()
        menu.addItem(item("Open Notch", #selector(openNotch), key: " ", modifiers: .function))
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

    @objc private func openNotch() { openAction() }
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
