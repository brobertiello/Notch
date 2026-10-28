import Foundation
import Observation
import os

/// Owns every module, which of them are enabled, and their start/stop lifecycle.
@MainActor
@Observable
final class ModuleRegistry {
    let modules: [any NotchModule]
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let activityCenter: ActivityCenter
    @ObservationIgnored private var running: Set<ModuleID> = []

    init(modules: [any NotchModule], settings: SettingsStore, activityCenter: ActivityCenter) {
        self.modules = modules
        self.settings = settings
        self.activityCenter = activityCenter
        activityCenter.enabledModules = enabledIDs
    }

    /// Enabled modules plus the fixed pages (Home, Settings).
    var enabledIDs: Set<ModuleID> {
        Set(ModuleID.allCases).subtracting(settings.disabledModules)
    }

    func isEnabled(_ id: ModuleID) -> Bool { enabledIDs.contains(id) }

    func module(_ id: ModuleID) -> (any NotchModule)? { modules.first { $0.id == id } }

    var enabledModules: [any NotchModule] { modules.filter { isEnabled($0.id) } }

    func tabs(on side: TabSide) -> [any NotchModule] {
        enabledModules.filter { $0.tabSide == side }
    }

    /// Tab order used for ⌘1–⌘8: Home, left tabs, right tabs, Settings.
    var tabOrder: [ModuleID] {
        [.home] + tabs(on: .left).map(\.id) + tabs(on: .right).map(\.id) + [.settings]
    }

    func setEnabled(_ id: ModuleID, _ on: Bool) {
        guard !id.isFixedPage, isEnabled(id) != on else { return }
        settings.setModule(id, enabled: on)
        activityCenter.enabledModules = enabledIDs
        if on { startIfNeeded(id) } else { stopIfRunning(id) }
    }

    func startEnabled() {
        for module in enabledModules { startIfNeeded(module.id) }
    }

    func stopAll() {
        for id in running { stopIfRunning(id) }
    }

    private func startIfNeeded(_ id: ModuleID) {
        guard let module = module(id), !running.contains(id) else { return }
        running.insert(id)
        Logger.app.debug("start \(id.rawValue)")
        module.start()
    }

    private func stopIfRunning(_ id: ModuleID) {
        guard let module = module(id), running.contains(id) else { return }
        running.remove(id)
        Logger.app.debug("stop \(id.rawValue)")
        module.stop()
        activityCenter.retractAll(from: id)
    }
}
