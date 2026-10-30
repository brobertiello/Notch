import SwiftUI

/// The Mac's performance (System tab): CPU, memory, GPU, network, disk and battery with
/// temperatures, the busiest processes, and what Notch itself is doing. Samples only while the
/// page is on screen; in the background it only raises alerts (`SystemAlerts`).
@MainActor
final class SystemModule: NotchModule {
    let id = ModuleID.system
    let title = "System"
    let icon = "gauge.with.dots.needle.33percent"
    let summary = "CPU, memory, network, disk, battery, temperatures"
    let tabSide = TabSide.right

    let monitor = SystemMonitor()
    /// For the Notch card (every module's activity).
    weak var registry: ModuleRegistry?
    /// Charger, low battery, headphones, memory pressure, busy apps (nil in tests).
    private let alerts: SystemAlerts?

    init(activityCenter: ActivityCenter? = nil, settings: SettingsStore? = nil) {
        alerts = activityCenter.flatMap { center in settings.map { SystemAlerts(activityCenter: center, settings: $0) } }
    }

    var activity: ModuleActivity? { nil }

    func start() { alerts?.start() }
    func stop() {
        monitor.stop()
        alerts?.stop()
    }

    func pageView() -> AnyView {
        AnyView(SystemPage(monitor: monitor, registry: registry))
    }
}
