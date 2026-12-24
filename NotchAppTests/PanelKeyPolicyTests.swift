import Testing
@testable import Notch

/// Spec: SPEC §3 Keyboard — "on Shelf and Tools, arrows / Return / Space / Delete act on the
/// page (not while typing, and not when the panel was opened by hovering)"; the Web page's
/// ⌘F / ⌘G / zoom shortcuts belong to the Web page only. Hot keys are global, so every key
/// the panel takes is a key the front app loses.
@Suite("PanelKeyPolicy")
struct PanelKeyPolicyTests {
    private func keys(mode: NotchMode = .expanded, hover: Bool = false, editing: Bool = false,
                      tab: ModuleID) -> PanelKeys {
        PanelKeyPolicy.keys(mode: mode, openedByHover: hover, isEditing: editing, visibleTab: tab)
    }

    // MARK: - Navigation keys (arrows, Return, Space, Delete, P)

    @Test("Shelf and Tools take the navigation keys", arguments: [ModuleID.shelf, .tools])
    func navigationOnListPages(tab: ModuleID) {
        #expect(keys(tab: tab).contains(.navigation))
    }

    @Test("Other pages leave the navigation keys to the front app",
          arguments: [ModuleID.home, .media, .agents, .web, .mirror, .system])
    func noNavigationElsewhere(tab: ModuleID) {
        #expect(!keys(tab: tab).contains(.navigation))
    }

    @Test("A hover-opened panel never takes the navigation keys", arguments: [ModuleID.shelf, .tools])
    func hoverOpenedTakesNoNavigation(tab: ModuleID) {
        #expect(!keys(hover: true, tab: tab).contains(.navigation))
    }

    @Test("Typing in a field keeps the navigation keys in the field", arguments: [ModuleID.shelf, .tools])
    func editingTakesNoNavigation(tab: ModuleID) {
        #expect(!keys(editing: true, tab: tab).contains(.navigation))
    }

    // MARK: - Page shortcuts (⌘F, ⌘G, ⇧⌘G, ⌘=, ⌘−, ⌘0)

    @Test("Only the Web page takes the page shortcuts")
    func pageShortcutsOnWeb() {
        #expect(keys(tab: .web).contains(.pageShortcuts))
    }

    @Test("⌘F and zoom stay with the front app on every other page",
          arguments: [ModuleID.home, .media, .shelf, .tools, .agents, .mirror, .system])
    func noPageShortcutsElsewhere(tab: ModuleID) {
        #expect(!keys(tab: tab).contains(.pageShortcuts))
    }

    @Test("The Web page keeps its shortcuts while its address bar is edited or it was hover-opened")
    func pageShortcutsSurviveEditingAndHover() {
        #expect(keys(editing: true, tab: .web).contains(.pageShortcuts))
        #expect(keys(hover: true, tab: .web).contains(.pageShortcuts))
    }

    // MARK: - Not expanded

    @Test("A closed, peeking or drag-target notch takes no keys",
          arguments: [NotchMode.closed, .peek, .dragTarget], [ModuleID.shelf, .tools, .web])
    func nothingUnlessExpanded(mode: NotchMode, tab: ModuleID) {
        #expect(keys(mode: mode, tab: tab).isEmpty)
    }
}
