import AppKit
import WebKit

/// Borderless, non-activating panel that sits over the hardware notch.
///
/// It never becomes key (so it never steals focus from the front app) except while a text
/// field is actively being edited: call `beginTextInput()` / `endTextInput()` around that.
final class NotchPanel: NSPanel {
    private(set) var wantsKeyForTextInput = false {
        didSet { if oldValue != wantsKeyForTextInput { onTextInputChange?(wantsKeyForTextInput) } }
    }
    /// Lets the controller suspend its Esc hot key while a field is edited (Esc then cancels an
    /// input-method candidate or ends editing, instead of closing the panel).
    var onTextInputChange: ((Bool) -> Void)?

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

    /// Makes the open panel key so a field that appears on a click (not a click in the field
    /// itself) can take typing straight away — the timer's minutes, the Find bar.
    static func beginTextInputInVisiblePanel() {
        let panel = NSApp.windows.lazy.compactMap { $0 as? NotchPanel }.first { $0.isVisible && $0.frame.height > 100 }
        panel?.beginTextInput()
    }

    /// Set by a field's submit action to keep typing after Return (the Find bar).
    var returnKeepsTextInput = false

    func beginTextInput() {
        wantsKeyForTextInput = true
        makeKey()
    }

    func endTextInput() {
        guard wantsKeyForTextInput else { return }
        wantsKeyForTextInput = false
        makeFirstResponder(nil)
        // Calling resignKey() directly doesn't move keyboard focus. Ordering the panel out and
        // back makes the window server hand key status back to the active app's window.
        if isKeyWindow {
            orderOut(nil)
            orderFrontRegardless()
        }
    }

    // MARK: Focus on demand

    /// Clicking a text field makes the panel key for typing; everything else leaves focus with
    /// the front app. Return (submit) or the field ending editing hands focus back.
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            let onTextInput = contentView?.hitTest(event.locationInWindow).map(Self.isTextInput) ?? false
            if onTextInput, !wantsKeyForTextInput { beginTextInput() }
            super.sendEvent(event)
            // A click anywhere else in the panel (a button, a tab) ends typing. Deferred so a
            // button reading the field's text (e.g. "Add") still sees it.
            if !onTextInput, wantsKeyForTextInput {
                DispatchQueue.main.async { [weak self] in self?.endTextInput() }
            }
        case .keyDown where wantsKeyForTextInput && Self.isAppCommand(event):
            // ⌘Q/⌘H/⌘W/⌘M/⌘, meant for another app must not quit or hide Notch while it has
            // the keyboard for typing.
            break
        case .keyDown where wantsKeyForTextInput && !isComposing:
            let isReturn = event.keyCode == 36 || event.keyCode == 76
            let isEscape = event.keyCode == 53
            let inWebView = (firstResponder as? NSView).map(Self.isInWebView) ?? false
            super.sendEvent(event)
            // In a web page Return is just typing (comments, editors), and a field may ask to keep
            // the keyboard (Find: Return = next match); otherwise Return and Esc hand focus back.
            let ends = isEscape || (isReturn && !inWebView && !returnKeepsTextInput)
            returnKeepsTextInput = false
            // Let the field's onSubmit run first, then give the keyboard back.
            if ends { DispatchQueue.main.async { [weak self] in self?.endTextInput() } }
        default:
            super.sendEvent(event)
        }
    }

    /// An input method (Japanese, Chinese, …) has uncommitted text: Return/Esc belong to it.
    /// NSTextInputClient covers text fields and web pages alike.
    private var isComposing: Bool {
        (firstResponder as? NSTextInputClient)?.hasMarkedText() ?? false
    }

    private static func isInWebView(_ view: NSView) -> Bool {
        var current: NSView? = view
        while let candidate = current {
            if candidate is WKWebView { return true }
            current = candidate.superview
        }
        return false
    }

    private static func isAppCommand(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command) else { return false }
        return ["q", "h", "w", "m", ","].contains(event.charactersIgnoringModifiers?.lowercased() ?? "")
    }

    override func resignKey() {
        super.resignKey()
        wantsKeyForTextInput = false
    }

    private static func isTextInput(_ view: NSView) -> Bool {
        var current: NSView? = view
        while let candidate = current {
            if let field = candidate as? NSTextField, field.isEditable { return true }
            if let text = candidate as? NSTextView, text.isEditable { return true }
            // Web pages need the keyboard (forms, page search, arrow-key scrolling).
            if candidate is WKWebView { return true }
            current = candidate.superview
        }
        return false
    }

}
