import Foundation
import Observation
import ServiceManagement
import os

/// App settings, persisted in `UserDefaults`.
@MainActor
@Observable
final class SettingsStore {
    private enum Key {
        static let disabledModules = "disabledModules"
        static let openOnHover = "openOnHover"
        static let hideOverFullScreen = "hideOverFullScreen"
        static let showOnExternalDisplays = "showOnExternalDisplays"
        static let didApplyLaunchAtLoginDefault = "didApplyLaunchAtLoginDefault"
    }

    @ObservationIgnored private let defaults: UserDefaults

    /// Persisted as the *disabled* set so modules added in later versions start enabled.
    /// Change it only through `ModuleRegistry.setEnabled`, which also starts/stops the module.
    private(set) var disabledModules: Set<ModuleID> {
        didSet { defaults.set(disabledModules.map(\.rawValue).sorted(), forKey: Key.disabledModules) }
    }
    var openOnHover: Bool {
        didSet { defaults.set(openOnHover, forKey: Key.openOnHover) }
    }
    var hideOverFullScreen: Bool {
        didSet { defaults.set(hideOverFullScreen, forKey: Key.hideOverFullScreen) }
    }
    var showOnExternalDisplays: Bool {
        didSet { defaults.set(showOnExternalDisplays, forKey: Key.showOnExternalDisplays) }
    }
    /// Mirrors `SMAppService.mainApp`; the system is the source of truth.
    private(set) var launchAtLogin: Bool

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        disabledModules = Set((defaults.stringArray(forKey: Key.disabledModules) ?? []).compactMap(ModuleID.init(rawValue:)))
        openOnHover = defaults.object(forKey: Key.openOnHover) as? Bool ?? false
        hideOverFullScreen = defaults.object(forKey: Key.hideOverFullScreen) as? Bool ?? true
        showOnExternalDisplays = defaults.object(forKey: Key.showOnExternalDisplays) as? Bool ?? false
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setModule(_ id: ModuleID, enabled: Bool) {
        guard !id.isFixedPage else { return }
        if enabled { disabledModules.remove(id) } else { disabledModules.insert(id) }
    }

    /// Spec default is "on". Applied once, and only for Release builds, so debug builds in
    /// DerivedData don't register themselves as login items.
    func applyLaunchAtLoginDefaultIfNeeded() {
        #if !DEBUG
        guard !defaults.bool(forKey: Key.didApplyLaunchAtLoginDefault) else { return }
        defaults.set(true, forKey: Key.didApplyLaunchAtLoginDefault)
        setLaunchAtLogin(true)
        #endif
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            Logger.app.error("Launch at login \(on ? "register" : "unregister") failed: \(error.localizedDescription)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

extension Logger {
    static let app = Logger(subsystem: "com.brobertiello.notch", category: "app")
}
