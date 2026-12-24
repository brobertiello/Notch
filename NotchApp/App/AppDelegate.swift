import AppKit
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var settings: SettingsStore!
    private(set) var activityCenter: ActivityCenter!
    private(set) var registry: ModuleRegistry!
    private var screenManager: ScreenManager!
    private var statusItem: StatusItemController!
    private var toggleHotKey: HotKeyCenter.Token?
    private var shortcutLoop: ObservationLoop?
    /// The shortcut actually registered (differs from the setting if registration failed).
    private var activeToggleShortcut = ToggleShortcut.off
    private var settingsObserver: NSObjectProtocol?
    private(set) var settingsWindow: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Unit tests run inside the app as the test host; don't put panels on screen.
        guard !Self.isRunningTests else { return }

        NSApp.setActivationPolicy(.accessory)

        settings = SettingsStore()
        activityCenter = ActivityCenter()
        // Web media reaches the Media module through Now Playing; this carries the extras.
        let inApp = InAppPlayback()
        let modules: [any NotchModule] = [HomeModule(activityCenter: activityCenter, settings: settings), MediaModule(activityCenter: activityCenter, inApp: inApp), ShelfModule(),
                                          ToolsModule(activityCenter: activityCenter), AgentsModule(activityCenter: activityCenter),
                                          WebModule(inApp: inApp), MirrorModule(), SystemModule(activityCenter: activityCenter, settings: settings)]
        registry = ModuleRegistry(modules: modules, settings: settings, activityCenter: activityCenter)
        (registry.module(.system) as? SystemModule)?.registry = registry
        screenManager = ScreenManager(registry: registry, activityCenter: activityCenter, settings: settings)
        // Web downloads land on the Shelf while it's on.
        (registry.module(.web) as? WebModule)?.browser.downloads.deliver = { [weak registry] urls in
            guard let registry, registry.isEnabled(.shelf), let shelf = registry.module(.shelf) as? ShelfModule else { return false }
            shelf.keep(urls, moving: true)
            return true
        }

        registry.startEnabled()
        screenManager.start()
        settings.applyLaunchAtLoginDefaultIfNeeded()

        // The shortcut (or a module) asked for the panel and no display has one: show where
        // to turn it on rather than doing nothing.
        screenManager.onNoPanel = { [weak self] in self?.showSettingsWindow(section: .general) }

        statusItem = StatusItemController(
            menuAction: { [weak self] in NotchPlacement.menuAction(panelCount: self?.screenManager.panelCount ?? 0) },
            open: { [weak self] in self?.screenManager.open() },
            showOnThisDisplay: { [weak self] in self?.screenManager.showOnThisDisplay() },
            openSettings: { [weak self] in self?.showSettingsWindow() },
            activityCenter: activityCenter
        )

        // The show/hide shortcut (Settings › Shortcuts; Fn+Space by default), re-registered on change.
        registerToggleShortcut()
        shortcutLoop = ObservationLoop(read: { [weak self] in _ = self?.settings.toggleShortcut }) { [weak self] in
            self?.registerToggleShortcut()
        }

        settingsObserver = NotificationCenter.default.addObserver(forName: NotchCommands.settingsWindow, object: nil, queue: .main) { [weak self] note in
            let module = (note.userInfo?["module"] as? String).flatMap(ModuleID.init(rawValue:))
            MainActor.assumeIsolated { self?.showSettingsWindow(section: module.map(SettingsSection.module)) }
        }

        #if DEBUG
        debugControl = DebugControl(screenManager: screenManager, registry: registry, activityCenter: activityCenter)
        #endif
    }

    #if DEBUG
    private var debugControl: DebugControl?
    #endif

    private func registerToggleShortcut() {
        let wanted = settings.toggleShortcut
        if let toggleHotKey { HotKeyCenter.shared.unregister(toggleHotKey) }
        toggleHotKey = nil
        settings.toggleShortcutError = nil
        guard let modifiers = wanted.carbonModifiers else {
            activeToggleShortcut = wanted
            return
        }
        toggleHotKey = HotKeyCenter.shared.register(keyCode: HotKeyCenter.Key.space, modifiers: modifiers) { [weak self] in
            self?.screenManager.toggle()
        }
        if toggleHotKey != nil {
            activeToggleShortcut = wanted
        } else {
            // Taken by another app: say so and put the previous shortcut back.
            Logger.app.error("\(wanted.label) is already taken by another app")
            settings.toggleShortcutError = "\(wanted.label) is used by another app — kept \(activeToggleShortcut.label)"
            if let previous = activeToggleShortcut.carbonModifiers {
                toggleHotKey = HotKeyCenter.shared.register(keyCode: HotKeyCenter.Key.space, modifiers: previous) { [weak self] in
                    self?.screenManager.toggle()
                }
            }
        }
    }

    /// The full Settings window (SPEC M9), from the status menu or the in-panel Settings page.
    func showSettingsWindow(section: SettingsSection? = nil) {
        screenManager.closeAll()
        let controller = settingsWindow ?? SettingsWindowController(settings: settings, registry: registry)
        settingsWindow = controller
        controller.show(section: section)
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard !Self.isRunningTests else { return }
        screenManager.stop()
        registry.stopAll()
    }

    private static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil
    }
}
