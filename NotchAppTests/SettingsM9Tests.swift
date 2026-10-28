import CoreGraphics
import SwiftUI
import Testing
@testable import Notch

/// M9: tab order, Home card picker, toggle shortcut presets, full-screen detection.

@MainActor
private final class StubModule: NotchModule {
    let id: ModuleID
    let title: String
    let icon = "circle"
    let summary = ""
    let tabSide: TabSide
    init(_ id: ModuleID, _ side: TabSide) {
        self.id = id
        title = id.rawValue
        tabSide = side
    }
    func start() {}
    func stop() {}
    func pageView() -> AnyView { AnyView(EmptyView()) }
}

@MainActor
private func makeRegistry() -> (ModuleRegistry, SettingsStore) {
    let defaults = UserDefaults(suiteName: "SettingsM9Tests-\(UUID().uuidString)")!
    let settings = SettingsStore(defaults: defaults)
    let modules: [any NotchModule] = [
        StubModule(.media, .left), StubModule(.shelf, .left), StubModule(.tools, .left),
        StubModule(.agents, .right), StubModule(.web, .right), StubModule(.mirror, .right),
    ]
    return (ModuleRegistry(modules: modules, settings: settings, activityCenter: ActivityCenter()), settings)
}

@Suite("Tab order")
@MainActor
struct TabOrderTests {
    @Test("Default order is registration order on each side")
    func defaultOrder() {
        let (registry, _) = makeRegistry()
        #expect(registry.tabs(on: .left).map(\.id) == [.media, .shelf, .tools])
        #expect(registry.tabs(on: .right).map(\.id) == [.agents, .web, .mirror])
        #expect(registry.tabOrder == [.home, .media, .shelf, .tools, .agents, .web, .mirror, .settings])
    }

    @Test("Moving a tab swaps it with its neighbour on the same side, and persists")
    func move() {
        let (registry, settings) = makeRegistry()
        registry.moveTab(.tools, by: -1)
        #expect(registry.tabs(on: .left).map(\.id) == [.media, .tools, .shelf])
        registry.moveTab(.tools, by: -1)
        #expect(registry.tabs(on: .left).map(\.id) == [.tools, .media, .shelf])
        registry.moveTab(.web, by: 1)
        #expect(registry.tabs(on: .right).map(\.id) == [.agents, .mirror, .web])
        #expect(!settings.tabOrder.isEmpty)
        // A new store on the same defaults would read this back; the right side is untouched by left moves.
        #expect(registry.tabs(on: .right).map(\.id) == [.agents, .mirror, .web])
    }

    @Test("Moving past either end is a no-op")
    func ends() {
        let (registry, _) = makeRegistry()
        registry.moveTab(.media, by: -1)
        registry.moveTab(.mirror, by: 1)
        #expect(registry.tabs(on: .left).map(\.id) == [.media, .shelf, .tools])
        #expect(registry.tabs(on: .right).map(\.id) == [.agents, .web, .mirror])
    }

    @Test("Moves step over disabled tabs")
    func stepsOverDisabled() {
        let (registry, _) = makeRegistry()
        registry.setEnabled(.shelf, false)                 // visible: media, tools
        registry.moveTab(.tools, by: -1)
        #expect(registry.tabs(on: .left).map(\.id) == [.tools, .media])
    }

    @Test("Disabled modules drop out but keep their place for when they come back")
    func disabledKeepsPlace() {
        let (registry, _) = makeRegistry()
        registry.moveTab(.tools, by: -1)        // media, tools, shelf
        registry.setEnabled(.tools, false)
        #expect(registry.tabs(on: .left).map(\.id) == [.media, .shelf])
        registry.setEnabled(.tools, true)
        #expect(registry.tabs(on: .left).map(\.id) == [.media, .tools, .shelf])
    }
}

@Suite("Home card picker")
@MainActor
struct HomeCardPickerTests {
    @Test("Cards are shown by default; hiding persists in settings")
    func toggle() {
        let (registry, settings) = makeRegistry()
        #expect(registry.showsHomeCard(.media))
        registry.setShowsHomeCard(.media, false)
        #expect(!registry.showsHomeCard(.media))
        #expect(settings.hiddenHomeCards == [.media])
        registry.setShowsHomeCard(.media, true)
        #expect(settings.hiddenHomeCards.isEmpty)
    }
}

@Suite("Toggle shortcut presets")
struct ToggleShortcutTests {
    @Test("Each preset maps to a Carbon modifier mask; Off has none")
    func masks() {
        #expect(ToggleShortcut.fnSpace.carbonModifiers == HotKeyCenter.Modifier.function)
        #expect(ToggleShortcut.optionSpace.carbonModifiers == HotKeyCenter.Modifier.option)
        #expect(!ToggleShortcut.allCases.map(\.rawValue).contains("controlOptionSpace")) // macOS input-source switch
        #expect(ToggleShortcut.commandShiftSpace.carbonModifiers == HotKeyCenter.Modifier.command | HotKeyCenter.Modifier.shift)
        #expect(ToggleShortcut.off.carbonModifiers == nil)
        #expect(Set(ToggleShortcut.allCases.map(\.label)).count == ToggleShortcut.allCases.count)
    }

    @Test("Fn Space is the default and the choice persists")
    @MainActor
    func persistence() {
        let defaults = UserDefaults(suiteName: "SettingsM9Tests-\(UUID().uuidString)")!
        let first = SettingsStore(defaults: defaults)
        #expect(first.toggleShortcut == .fnSpace)
        first.toggleShortcut = .commandShiftSpace
        #expect(SettingsStore(defaults: defaults).toggleShortcut == .commandShiftSpace)
    }
}

@Suite("Full-screen detection")
struct FullScreenDetectionTests {
    private let display = CGRect(x: 0, y: 0, width: 1470, height: 956)

    @Test("A window exactly covering the display is full screen")
    func covering() {
        #expect(FullScreenWatcher.isFullScreen(windowBounds: [display], displayBounds: display))
        #expect(FullScreenWatcher.isFullScreen(windowBounds: [CGRect(x: 0, y: 0, width: 1470.2, height: 955.9)], displayBounds: display))
    }

    @Test("Maximized (below the menu bar), smaller, or on another display isn't")
    func notFull() {
        #expect(!FullScreenWatcher.isFullScreen(windowBounds: [CGRect(x: 0, y: 32, width: 1470, height: 924)], displayBounds: display))
        #expect(!FullScreenWatcher.isFullScreen(windowBounds: [CGRect(x: 100, y: 100, width: 800, height: 600)], displayBounds: display))
        let external = CGRect(x: 1470, y: -200, width: 2560, height: 1440)
        #expect(!FullScreenWatcher.isFullScreen(windowBounds: [external], displayBounds: display))
        #expect(FullScreenWatcher.isFullScreen(windowBounds: [external], displayBounds: external))
        #expect(!FullScreenWatcher.isFullScreen(windowBounds: [], displayBounds: display))
    }
}

@Suite("Full-screen detection across apps")
struct FullScreenAnyAppTests {
    @Test("Any covering window counts, per display")
    func perDisplay() {
        let builtIn = CGRect(x: 0, y: 0, width: 1470, height: 956)
        let external = CGRect(x: 1470, y: -200, width: 2560, height: 1440)
        let windows = [builtIn, CGRect(x: 1600, y: 0, width: 900, height: 700)]  // video full screen + a normal window
        #expect(FullScreenWatcher.isFullScreen(windowBounds: windows, displayBounds: builtIn))
        #expect(!FullScreenWatcher.isFullScreen(windowBounds: windows, displayBounds: external))
    }
}
