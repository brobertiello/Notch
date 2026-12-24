import AppKit

/// Keeps one `NotchWindowController` per eligible screen: every screen with a hardware
/// notch, plus notchless screens (virtual notch) when "Show on external displays" is on.
/// Rebuilds on display changes (lid close, monitor plug/unplug, resolution change).
@MainActor
final class ScreenManager {
    private let registry: ModuleRegistry
    private let activityCenter: ActivityCenter
    let settings: SettingsStore
    private var controllers: [CGDirectDisplayID: NotchWindowController] = [:]
    private var screenObserver: NSObjectProtocol?
    private var commandObservers: [NSObjectProtocol] = []
    private let fullScreen = FullScreenWatcher()
    private var hideLoop: ObservationLoop?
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
        settingsLoop = ObservationLoop(read: { [weak self] in
            _ = self?.settings.showOnExternalDisplays
            _ = self?.settings.notchCalibration
        }) { [weak self] in
            self?.rebuild()
        }
        fullScreen.onChange = { [weak self] _ in self?.applyFullScreenHiding() }
        hideLoop = ObservationLoop(read: { [weak self] in _ = self?.settings.hideOverFullScreen }) { [weak self] in
            self?.syncFullScreenWatching()
        }
        syncFullScreenWatching()
        let center = NotificationCenter.default
        commandObservers = [
            center.addObserver(forName: NotchCommands.openTab, object: nil, queue: .main) { [weak self] note in
                let tab = (note.userInfo?["tab"] as? String).flatMap(ModuleID.init(rawValue:))
                MainActor.assumeIsolated { self?.open(tab: tab) }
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
        hideLoop?.cancel()
        fullScreen.stop()
        settingsLoop?.cancel()
        controllers.values.forEach { $0.tearDown() }
        controllers.removeAll()
    }

    /// The panel on the screen under the mouse, else the first one — skipping panels hidden over
    /// a full-screen app.
    var activeController: NotchWindowController? {
        let visible = controllers.filter { !$0.value.isHidden }
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
           let id = screen.displayID, let controller = visible[id] {
            return controller
        }
        return visible.values.first { $0.model.geometry.hasHardwareNotch } ?? visible.values.first
    }

    /// Watches for full-screen apps only while "Hide over full-screen apps" is on.
    private func syncFullScreenWatching() {
        if settings.hideOverFullScreen { fullScreen.start() } else { fullScreen.stop() }
        applyFullScreenHiding()
    }

    private func applyFullScreenHiding() {
        let hidden = settings.hideOverFullScreen ? fullScreen.fullScreenDisplays : []
        for (id, controller) in controllers { controller.setHidden(hidden.contains(id)) }
    }

    func closeAll() {
        controllers.values.forEach { $0.close() }
    }

    /// How many displays have a panel (0: no display with a notch, and external displays are off).
    var panelCount: Int { controllers.count }

    /// Called when the panel is asked for and no display has one: nothing would happen otherwise.
    var onNoPanel: (() -> Void)?

    /// Opens the active panel (on `tab`, if given).
    func open(tab: ModuleID? = nil) {
        guard panelCount > 0 else {
            onNoPanel?()
            return
        }
        activeController?.open(tab: tab)
    }

    /// Closes whichever panel is open (on any screen); otherwise opens the active one.
    func toggle() {
        if controllers.values.contains(where: \.isExpanded) {
            closeAll()
        } else {
            open()
        }
    }

    /// Turns on "Show on external displays" (which puts a virtual notch on every display) and
    /// opens the panel on the display under the pointer.
    func showOnThisDisplay() {
        settings.showOnExternalDisplays = true
        rebuild()
        activeController?.open()
    }

    private func rebuild() {
        var geometries: [CGDirectDisplayID: NotchGeometry] = [:]
        var displays: [NotchPlacement.Display] = []
        for screen in NSScreen.screens {
            guard let id = screen.displayID else { continue }
            let geometry = NotchGeometry.from(screen).calibrated(settings.notchCalibration)
            geometries[id] = geometry
            displays.append(NotchPlacement.Display(id: id, hasHardwareNotch: geometry.hasHardwareNotch))
        }
        let eligible = NotchPlacement.displays(displays, showOnExternalDisplays: settings.showOnExternalDisplays)
        var seen: Set<CGDirectDisplayID> = []
        for id in eligible {
            guard let geometry = geometries[id] else { continue }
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
                controller.setHidden(settings.hideOverFullScreen && fullScreen.fullScreenDisplays.contains(id))
            }
        }
        for (id, controller) in controllers where !seen.contains(id) {
            controller.tearDown()
            controllers[id] = nil
        }
        if settings.hideOverFullScreen { fullScreen.check() } // display layout changed
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
