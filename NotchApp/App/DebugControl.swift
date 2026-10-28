#if DEBUG
import AppKit
import os

/// Debug-only remote control so the panel can be driven from a shell during development
/// (`scripts/notch-debug.swift <command>`), e.g. to screenshot states without clicking.
///
/// Commands: open, close, toggle, peek, tab:<moduleID>, enable:<moduleID>, disable:<moduleID>,
/// simulate:<0-3> (LiveActivity.Kind raw value), clear.
@MainActor
final class DebugControl {
    static let notificationName = Notification.Name("com.brobertiello.notch.debug")

    private var observer: NSObjectProtocol?
    private let debugActivities: DebugActivities

    init(screenManager: ScreenManager, registry: ModuleRegistry, activityCenter: ActivityCenter) {
        debugActivities = DebugActivities(center: activityCenter)
        observer = DistributedNotificationCenter.default().addObserver(forName: Self.notificationName, object: nil, queue: .main) { [weak self, weak screenManager, weak registry] note in
            let command = note.object as? String ?? ""
            MainActor.assumeIsolated {
                guard let self, let screenManager, let registry else { return }
                self.run(command, screenManager: screenManager, registry: registry)
            }
        }
    }

    private func run(_ command: String, screenManager: ScreenManager, registry: ModuleRegistry) {
        let parts = command.split(separator: ":", maxSplits: 1).map(String.init)
        let argument = parts.count > 1 ? parts[1] : ""
        switch parts.first {
        case "open": screenManager.activeController?.open()
        case "close": screenManager.closeAll()
        case "toggle": screenManager.toggle()
        case "peek": screenManager.activeController?.peek()
        case "tab": ModuleID(rawValue: argument).map { screenManager.activeController?.open(tab: $0) }
        case "enable": ModuleID(rawValue: argument).map { registry.setEnabled($0, true) }
        case "disable": ModuleID(rawValue: argument).map { registry.setEnabled($0, false) }
        case "simulate": Int(argument).flatMap(LiveActivity.Kind.init(rawValue:)).map(debugActivities.simulate)
        case "clear": debugActivities.clear()
        default: Logger.app.error("Unknown debug command: \(command)")
        }
    }
}
#endif
