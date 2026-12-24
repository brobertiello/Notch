import CoreGraphics
import Testing
@testable import Notch

/// Spec: SPEC §3 "External displays" — the panel lives on every display with a hardware notch,
/// and on the others (as a virtual notch) only when "Show on external displays" is on. When
/// that leaves no display at all (a Mac without a notch, or a MacBook with its lid closed),
/// Notch must say so and offer the way out instead of silently doing nothing.
@Suite("NotchPlacement")
struct NotchPlacementTests {
    private let builtIn = NotchPlacement.Display(id: 1, hasHardwareNotch: true)
    private let external = NotchPlacement.Display(id: 2, hasHardwareNotch: false)
    private let secondExternal = NotchPlacement.Display(id: 3, hasHardwareNotch: false)

    // MARK: - Which displays get a panel

    @Test("Only the notched display gets a panel by default")
    func notchedOnly() {
        #expect(NotchPlacement.displays([builtIn, external], showOnExternalDisplays: false) == [1])
    }

    @Test("\"Show on external displays\" adds every other display")
    func externalDisplays() {
        #expect(NotchPlacement.displays([builtIn, external, secondExternal], showOnExternalDisplays: true) == [1, 2, 3])
    }

    @Test("A Mac with no notch gets no panel until external displays are turned on")
    func noNotchAnywhere() {
        #expect(NotchPlacement.displays([external, secondExternal], showOnExternalDisplays: false).isEmpty)
        #expect(NotchPlacement.displays([external, secondExternal], showOnExternalDisplays: true) == [2, 3])
    }

    @Test("No displays, no panels")
    func noDisplays() {
        #expect(NotchPlacement.displays([], showOnExternalDisplays: true).isEmpty)
    }

    // MARK: - What the menu bar item offers

    @Test("With a panel somewhere, the menu opens it")
    func menuOpens() {
        #expect(NotchPlacement.menuAction(panelCount: 1) == .open)
        #expect(NotchPlacement.menuAction(panelCount: 1).title == "Open Notch")
    }

    @Test("With no panel anywhere, the menu offers to show one on this display")
    func menuOffersThisDisplay() {
        #expect(NotchPlacement.menuAction(panelCount: 0) == .showOnThisDisplay)
        #expect(NotchPlacement.menuAction(panelCount: 0).title == "Show Notch on This Display")
    }
}
