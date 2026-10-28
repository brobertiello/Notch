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

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Unit tests run inside the app as the test host; don't put panels on screen.
        guard !Self.isRunningTests else { return }

        NSApp.setActivationPolicy(.accessory)

        settings = SettingsStore()
        activityCenter = ActivityCenter()
        let modules: [any NotchModule] = [HomeModule(), MediaModule(activityCenter: activityCenter), ShelfModule(), ToolsModule(activityCenter: activityCenter),
                                          AgentsModule(activityCenter: activityCenter)] + PlaceholderModule.all()
        registry = ModuleRegistry(modules: modules, settings: settings, activityCenter: activityCenter)
        screenManager = ScreenManager(registry: registry, activityCenter: activityCenter, settings: settings)

        registry.startEnabled()
        screenManager.start()
        settings.applyLaunchAtLoginDefaultIfNeeded()

        statusItem = StatusItemController(
            open: { [weak self] in self?.screenManager.activeController?.open() },
            openSettings: { [weak self] in self?.screenManager.activeController?.open(tab: .settings) },
            activityCenter: activityCenter
        )

        // Fn+Space toggles the panel (configurable in M9).
        toggleHotKey = HotKeyCenter.shared.register(keyCode: HotKeyCenter.Key.space, modifiers: HotKeyCenter.Modifier.function) { [weak self] in
            self?.screenManager.toggle()
        }
        if toggleHotKey == nil { Logger.app.error("Fn+Space is already taken; the toggle shortcut is unavailable") }

        #if DEBUG
        debugControl = DebugControl(screenManager: screenManager, registry: registry, activityCenter: activityCenter)
        #endif
    }

    #if DEBUG
    private var debugControl: DebugControl?
    #endif

    func applicationWillTerminate(_ notification: Notification) {
        guard !Self.isRunningTests else { return }
        screenManager.stop()
        registry.stopAll()
    }

    private static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil
    }
}
