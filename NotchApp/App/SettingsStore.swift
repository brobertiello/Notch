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
        static let tabOrder = "tabOrder"
        static let hiddenHomeCards = "hiddenHomeCards"
        static let toggleShortcut = "toggleShortcut"
        static let notchCalibration = "notchCalibration"
        static let trackpadSwipes = "trackpadSwipes"
        static let hapticFeedback = "hapticFeedback"
        static let accent = "accentColor"
        static let showsKeyboardHints = "showsKeyboardHints"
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
    /// Two fingers down over the notch open it, up close it, left/right act on the activity.
    var trackpadSwipes: Bool {
        didSet { defaults.set(trackpadSwipes, forKey: Key.trackpadSwipes) }
    }
    /// A trackpad tap when a swipe acts or a dragged file reaches a drop zone.
    var hapticFeedback: Bool {
        didSet { defaults.set(hapticFeedback, forKey: Key.hapticFeedback) }
    }
    /// Settings › Appearance › Accent: tabs, focus rings, the needs-you dot, Allow buttons, toasts.
    var accent: AccentChoice {
        didSet {
            defaults.set(accent.rawValue, forKey: Key.accent)
            Theme.Colors.accentChoice = accent
        }
    }
    /// Shortcut hints under lists and the Shelf.
    var showsKeyboardHints: Bool {
        didSet { defaults.set(showsKeyboardHints, forKey: Key.showsKeyboardHints) }
    }
    /// Mirrors `SMAppService.mainApp`; the system is the source of truth.
    private(set) var launchAtLogin: Bool
    /// User's tab order (SPEC M9 "reorder tabs"); modules not listed keep their registration order.
    var tabOrder: [ModuleID] {
        didSet { defaults.set(tabOrder.map(\.rawValue), forKey: Key.tabOrder) }
    }
    /// Modules whose Home card is hidden (SPEC M9 "choose Home cards").
    var hiddenHomeCards: Set<ModuleID> {
        didSet { defaults.set(hiddenHomeCards.map(\.rawValue).sorted(), forKey: Key.hiddenHomeCards) }
    }
    var toggleShortcut: ToggleShortcut {
        didSet { defaults.set(toggleShortcut.rawValue, forKey: Key.toggleShortcut) }
    }
    /// Lines the drawn notch up with the hardware notch (size, position, corners, fill).
    var notchCalibration: NotchCalibration {
        didSet { defaults.set(try? JSONEncoder().encode(notchCalibration), forKey: Key.notchCalibration) }
    }
    /// Fills the notch with the accent color while Notch alignment is on screen, so any part
    /// that sticks out past the hardware notch is easy to see. Not saved.
    var highlightNotch = false
    /// Set when the chosen shortcut couldn't be registered (another app owns it); shown in
    /// Settings › Shortcuts. The previous shortcut stays active.
    var toggleShortcutError: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        disabledModules = Set((defaults.stringArray(forKey: Key.disabledModules) ?? []).compactMap(ModuleID.init(rawValue:)))
        openOnHover = defaults.object(forKey: Key.openOnHover) as? Bool ?? false
        hideOverFullScreen = defaults.object(forKey: Key.hideOverFullScreen) as? Bool ?? true
        showOnExternalDisplays = defaults.object(forKey: Key.showOnExternalDisplays) as? Bool ?? false
        trackpadSwipes = defaults.object(forKey: Key.trackpadSwipes) as? Bool ?? true
        hapticFeedback = defaults.object(forKey: Key.hapticFeedback) as? Bool ?? true
        accent = defaults.string(forKey: Key.accent).flatMap(AccentChoice.init(rawValue:)) ?? .amber
        showsKeyboardHints = defaults.object(forKey: Key.showsKeyboardHints) as? Bool ?? false
        tabOrder = (defaults.stringArray(forKey: Key.tabOrder) ?? []).compactMap(ModuleID.init(rawValue:))
        hiddenHomeCards = Set((defaults.stringArray(forKey: Key.hiddenHomeCards) ?? []).compactMap(ModuleID.init(rawValue:)))
        toggleShortcut = defaults.string(forKey: Key.toggleShortcut).flatMap(ToggleShortcut.init(rawValue:)) ?? .fnSpace
        notchCalibration = defaults.data(forKey: Key.notchCalibration)
            .flatMap { try? JSONDecoder().decode(NotchCalibration.self, from: $0) } ?? .standard
        launchAtLogin = SMAppService.mainApp.status == .enabled
        Theme.Colors.accentChoice = accent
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
        notchCalibration = defaults.data(forKey: Key.notchCalibration)
            .flatMap { try? JSONDecoder().decode(NotchCalibration.self, from: $0) } ?? .standard
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

extension Logger {
    static let app = Logger(subsystem: "com.brobertiello.notch", category: "app")
}

/// Choices for the global show/hide shortcut (Carbon hot keys, no permission needed).
/// Fn+Space is the default: ⌥Space is commonly taken (it is on the owner's Mac).
enum ToggleShortcut: String, CaseIterable, Sendable {
    // (No ⌃⌥Space: macOS uses it to switch input sources.)
    case fnSpace, optionSpace, commandShiftSpace, off

    var label: String {
        switch self {
        case .fnSpace: "Fn Space"
        case .optionSpace: "⌥ Space"
        case .commandShiftSpace: "⇧⌘ Space"
        case .off: "Off"
        }
    }

    /// Carbon modifier mask, or nil when off.
    var carbonModifiers: UInt32? {
        switch self {
        case .fnSpace: HotKeyCenter.Modifier.function
        case .optionSpace: HotKeyCenter.Modifier.option
        case .commandShiftSpace: HotKeyCenter.Modifier.command | HotKeyCenter.Modifier.shift
        case .off: nil
        }
    }
}
