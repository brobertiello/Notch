import SwiftUI
import UserNotifications
import os

/// Pomodoro, to-do and clipboard history (SPEC §2.2 Tools). Publishes the timer ears while a
/// Pomodoro phase runs (SPEC §1.1, priority 3) and owns the clipboard shortcut.
@MainActor
final class ToolsModule: NotchModule {
    let id = ModuleID.tools
    let title = "Tools"
    let icon = "timer"
    let summary = "Pomodoro, to-do, clipboard history"
    let tabSide = TabSide.left

    let timer = PomodoroTimer()
    let todos = TodoStore(directory: TodoStore.defaultDirectory(),
                          syncsWithReminders: UserDefaults.standard.object(forKey: TodoStore.syncKey) as? Bool ?? true)
    let clipboard = ClipboardHistory()
    var tabIndicator: TabIndicator? { timer.isRunning ? .dot(Theme.Colors.pomodoro) : nil }
    var activity: ModuleActivity? {
        let clipboardPart = clipboard.isPaused ? "clipboard paused" : "clipboard checked every 0.5 s"
        return ModuleActivity(detail: (timer.isRunning ? "Timer running · " : "") + clipboardPart,
                              level: timer.isRunning ? .active : .background)
    }

    /// SPEC asked for ⌘⇧V, but a global ⌘⇧V would swallow "Paste and Match Style" in every app;
    /// Fn+V matches the Fn+Space toggle (docs/DECISIONS.md).
    static let clipboardShortcutLabel = "Fn V"

    private let activityCenter: ActivityCenter
    private var runningLoop: ObservationLoop?
    private var isPublished = false
    private var clipboardHotKey: HotKeyCenter.Token?
    private static let activityID = "tools.pomodoro"

    init(activityCenter: ActivityCenter) {
        self.activityCenter = activityCenter
        timer.onPhaseFinished = { finished, next, number in
            Self.notify(finished: finished, next: next, number: number)
        }
        clipboard.onPasted = { NotchCommands.closePanel() }
    }

    func start() {
        timer.start()
        todos.start()
        clipboard.start()
        runningLoop = ObservationLoop(read: { [weak self] in _ = self?.timer.isRunning }) { [weak self] in
            self?.syncActivity()
        }
        syncActivity()
        clipboardHotKey = HotKeyCenter.shared.register(keyCode: HotKeyCenter.Key.v, modifiers: HotKeyCenter.Modifier.function) {
            NotchCommands.open(.tools)
        }
    }

    func stop() {
        runningLoop?.cancel()
        runningLoop = nil
        if let clipboardHotKey { HotKeyCenter.shared.unregister(clipboardHotKey) }
        clipboardHotKey = nil
        timer.stop()
        todos.stop()
        clipboard.stop()
        activityCenter.retract(id: Self.activityID)
        isPublished = false
    }

    func pageView() -> AnyView {
        AnyView(ToolsPage(timer: timer, todos: todos, clipboard: clipboard, clipboardShortcut: Self.clipboardShortcutLabel))
    }

    func homeCard() -> AnyView? { AnyView(PomodoroHomeCard(timer: timer)) }

    /// Timer ears and peek only while a phase is running; the views observe the timer.
    private func syncActivity() {
        let running = timer.isRunning
        guard running != isPublished else { return }
        isPublished = running
        if running {
            Self.requestNotificationPermissionOnce()
            activityCenter.publish(LiveActivity(
                id: Self.activityID, kind: .timer, moduleID: .tools, width: Theme.Size.closedWidthTimer,
                leftEar: AnyView(TimerEarLeft(timer: timer)),
                rightEar: AnyView(TimerEarRight(timer: timer)),
                peek: AnyView(TimerPeek(timer: timer))
            ))
        } else {
            activityCenter.retract(id: Self.activityID)
        }
    }

    // MARK: Notifications (SPEC: notification + optional sound at transitions)

    /// UserDefaults key; sound defaults to on (settings UI in M9).
    static let soundKey = "pomodoroSound"

    private static func requestNotificationPermissionOnce() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error { Logger.tools.error("Notification permission: \(error.localizedDescription)") }
        }
    }

    private static func notify(finished: PomodoroPhase, next: PomodoroPhase, number: Int?) {
        let content = UNMutableNotificationContent()
        switch finished {
        case .focus:
            content.title = "Focus session done"
            content.body = next == .longBreak ? "Time for a long break." : "Time for a short break."
        case .shortBreak, .longBreak:
            content.title = "Break's over"
            content.body = "Ready for another focus session?"
        }
        if let number { content.subtitle = "Timer \(number)" }
        if UserDefaults.standard.object(forKey: soundKey) as? Bool ?? true { content.sound = .default }
        let request = UNNotificationRequest(identifier: "pomodoro-\(UUID().uuidString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
