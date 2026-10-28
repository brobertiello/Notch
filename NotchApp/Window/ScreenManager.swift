import AppKit

/// Keeps one `NotchWindowController` per eligible screen: every screen with a hardware
/// notch, plus notchless screens (virtual notch) when "Show on external displays" is on.
/// Rebuilds on display changes (lid close, monitor plug/unplug, resolution change).
@MainActor
final class ScreenManager {
    private let registry: ModuleRegistry
    private let activityCenter: ActivityCenter
    private let settings: SettingsStore
    private var controllers: [CGDirectDisplayID: NotchWindowController] = [:]
    private var screenObserver: NSObjectProtocol?
    private var commandObservers: [NSObjectProtocol] = []
    private var settingsLoop: ObservationLoop?

    init(registry: ModuleRegistry, activityCenter: ActivityCenter, settings: SettingsStore) {
        self.registry = registry
        self.activityCenter = activityCenter
        self.settings = settings
    }

    func start() {
        rebuild()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuild() }
        }
        settingsLoop = ObservationLoop(read: { [weak self] in _ = self?.settings.showOnExternalDisplays }) { [weak self] in
            self?.rebuild()
        }
        let center = NotificationCenter.default
        commandObservers = [
            center.addObserver(forName: NotchCommands.openTab, object: nil, queue: .main) { [weak self] note in
                let tab = (note.userInfo?["tab"] as? String).flatMap(ModuleID.init(rawValue:))
                MainActor.assumeIsolated { self?.activeController?.open(tab: tab) }
            },
            center.addObserver(forName: NotchCommands.close, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.closeAll() }
            },
        ]
    }

    func stop() {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        commandObservers.forEach(NotificationCenter.default.removeObserver)
        commandObservers = []
        settingsLoop?.cancel()
        controllers.values.forEach { $0.tearDown() }
        controllers.removeAll()
    }

    /// The panel on the screen under the mouse, else the first one.
    var activeController: NotchWindowController? {
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
           let id = screen.displayID, let controller = controllers[id] {
            return controller
        }
        return controllers.values.first { $0.model.geometry.hasHardwareNotch } ?? controllers.values.first
    }

    func closeAll() {
        controllers.values.forEach { $0.close() }
    }

    /// Closes whichever panel is open (on any screen); otherwise opens the active one.
    func toggle() {
        if controllers.values.contains(where: \.isExpanded) {
            closeAll()
        } else {
            activeController?.open()
        }
    }

    private func rebuild() {
        var seen: Set<CGDirectDisplayID> = []
        for screen in NSScreen.screens {
            guard let id = screen.displayID else { continue }
            let geometry = NotchGeometry.from(screen)
            guard geometry.hasHardwareNotch || settings.showOnExternalDisplays else { continue }
            seen.insert(id)
            if let existing = controllers[id] {
                existing.update(geometry: geometry)
            } else {
                let controller = NotchWindowController(displayID: id, geometry: geometry, registry: registry,
                                                       activityCenter: activityCenter, settings: settings)
                controller.onExpand = { [weak self] opened in
                    self?.controllers.values.filter { $0 !== opened }.forEach { $0.close() }
                }
                controllers[id] = controller
            }
        }
        for (id, controller) in controllers where !seen.contains(id) {
            controller.tearDown()
            controllers[id] = nil
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
