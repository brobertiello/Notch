import SwiftUI

/// The Mac's performance (System tab): CPU, memory, GPU, network, disk and battery with
/// temperatures, the busiest processes, and what Notch itself is doing. Samples only while the
/// page is on screen, so the module costs nothing otherwise.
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

    var activity: ModuleActivity? { nil }

    func start() {}
    func stop() { monitor.stop() }

    func pageView() -> AnyView {
        AnyView(SystemPage(monitor: monitor, registry: registry))
    }
}
