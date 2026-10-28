import AppKit

/// Borderless, non-activating panel that sits over the hardware notch.
///
/// It never becomes key (so it never steals focus from the front app) except while a text
/// field is actively being edited: call `beginTextInput()` / `endTextInput()` around that.
final class NotchPanel: NSPanel {
    private(set) var wantsKeyForTextInput = false

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // isFloatingPanel resets `level` to .floating, so it must be set first.
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { wantsKeyForTextInput }
    override var canBecomeMain: Bool { false }

    /// The panel lives in the menu bar area; don't let AppKit push it below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    func beginTextInput() {
        wantsKeyForTextInput = true
        makeKey()
    }

    func endTextInput() {
        wantsKeyForTextInput = false
        if isKeyWindow { resignKey() }
    }
}
