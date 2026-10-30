import AVFoundation
import AppKit
import ApplicationServices
import EventKit
import Observation
import SwiftUI
import UserNotifications

/// The full Settings window (SPEC M9): pages, per-module settings, permissions, shortcuts.
/// A plain AppKit window: the app is an accessory, so it activates while the window is open.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    let permissions = PermissionsStatus()
    private let navigation = SettingsNavigation()
    private let settings: SettingsStore
    /// Gets focus back when the window closes (Notch is an accessory app with no other windows).
    private var previousApp: NSRunningApplication?

    init(settings: SettingsStore, registry: ModuleRegistry) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        self.settings = settings
        super.init()
        window.title = "Notch Settings"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 640, height: 440)
        window.contentViewController = NSHostingController(rootView: SettingsView(settings: settings, registry: registry, permissions: permissions, navigation: navigation))
        window.delegate = self
        window.collectionBehavior = [.moveToActiveSpace]
        window.center()
    }

    func show(section: SettingsSection? = nil) {
        if let section { navigation.selection = section }
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != getpid() { previousApp = front }
        permissions.refresh()
        // Cooperative activation can refuse an accessory app; order the window front regardless
        // so it never opens behind the current app.
        window.orderFrontRegardless()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        settings.highlightNotch = false
        if let previousApp, !previousApp.isTerminated { previousApp.activate() }
        previousApp = nil
    }

    func windowDidBecomeKey(_ notification: Notification) {
        permissions.refresh() // the user may have changed something in System Settings
    }
}

/// Live status of every permission Notch can use, with deep links into System Settings.
@MainActor
@Observable
final class PermissionsStatus {
    enum State: Equatable, Sendable { case granted, denied, notAsked, unknown }

    struct Item: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        let purpose: String
        var state: State
        let settingsURL: URL
    }

    private(set) var items: [Item] = PermissionsStatus.baseItems

    private static func pane(_ anchor: String) -> URL {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
    }

    private static let baseItems: [Item] = [
        Item(id: "accessibility", title: "Accessibility", purpose: "⌥-click to paste from clipboard history", state: .unknown,
             settingsURL: pane("Privacy_Accessibility")),
        Item(id: "automation", title: "Automation (Spotify, Music)", purpose: "Fallback media controls and Apple Music Up next", state: .unknown,
             settingsURL: pane("Privacy_Automation")),
        Item(id: "calendar", title: "Calendars", purpose: "Next event on the Home page", state: .unknown,
             settingsURL: pane("Privacy_Calendars")),
        Item(id: "reminders", title: "Reminders", purpose: "To-do list synced with a Reminders list", state: .unknown,
             settingsURL: pane("Privacy_Reminders")),
        Item(id: "camera", title: "Camera", purpose: "Mirror page", state: .unknown,
             settingsURL: pane("Privacy_Camera")),
        Item(id: "notifications", title: "Notifications", purpose: "Pomodoro phase changes", state: .unknown,
             settingsURL: URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!),
    ]

    func refresh() {
        set("accessibility", AXIsProcessTrusted() ? .granted : .notAsked)
        // Automation can't be read without risking a prompt; it's asked per player on first use.
        set("automation", .unknown)
        let calendar: State = switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .authorized: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
        set("calendar", calendar)
        let reminders: State = switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess, .authorized: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
        set("reminders", reminders)
        let camera: State = switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
        set("camera", camera)
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let state: State = switch settings.authorizationStatus {
            case .authorized, .provisional: .granted
            case .notDetermined: .notAsked
            default: .denied
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.set("notifications", state) } }
        }
    }

    func open(_ item: Item) {
        NSWorkspace.shared.open(item.settingsURL)
    }

    private func set(_ id: String, _ state: State) {
        if let index = items.firstIndex(where: { $0.id == id }) { items[index].state = state }
    }
}
