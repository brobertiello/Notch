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

    /// Enabled modules on one side of the camera, in the user's tab order.
    func tabs(on side: TabSide) -> [any NotchModule] {
        let order = settings.tabOrder
        let sideModules = enabledModules.filter { $0.tabSide == side }
        return sideModules.enumerated().sorted { a, b in
            Self.rank(a.element.id, a.offset, order) < Self.rank(b.element.id, b.offset, order)
        }.map(\.element)
    }

    /// Listed modules first in the saved order; unlisted ones after, in registration order.
    private static func rank(_ id: ModuleID, _ registered: Int, _ order: [ModuleID]) -> (Int, Int) {
        (order.firstIndex(of: id) ?? Int.max, registered)
    }

    /// Moves a tab one place left (-1) or right (+1) among the tabs on its side.
    func moveTab(_ id: ModuleID, by offset: Int) {
        guard let module = module(id) else { return }
        let registered = modules.filter { $0.tabSide == module.tabSide }.map(\.id)
        let order = settings.tabOrder
        var ids = registered.sorted { a, b in
            Self.rank(a, registered.firstIndex(of: a) ?? 0, order) < Self.rank(b, registered.firstIndex(of: b) ?? 0, order)
        }
        guard let index = ids.firstIndex(of: id), offset != 0 else { return }
        // Step over disabled (hidden) modules so every move visibly changes the order.
        var target = index + offset.signum()
        while ids.indices.contains(target), !isEnabled(ids[target]) { target += offset.signum() }
        guard ids.indices.contains(target) else { return }
        ids.swapAt(index, target)
        let others = settings.tabOrder.filter { !ids.contains($0) }
        settings.tabOrder = others + ids
    }

    /// Whether a module's Home card is shown (SPEC M9 "choose Home cards").
    func showsHomeCard(_ id: ModuleID) -> Bool { !settings.hiddenHomeCards.contains(id) }

    func setShowsHomeCard(_ id: ModuleID, _ shown: Bool) {
        if shown { settings.hiddenHomeCards.remove(id) } else { settings.hiddenHomeCards.insert(id) }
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
