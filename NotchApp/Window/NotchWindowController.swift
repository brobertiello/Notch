import AppKit
import os
import SwiftUI

/// Owns one screen's notch panel. Every mode/activity change goes through `apply`, which
/// keeps the window frame equal to the visible shape so clicks outside it reach the apps
/// underneath: the window grows *before* an expanding animation and shrinks *after* a
/// collapsing one.
///
/// SwiftUI draws into a fixed-size canvas that stays centered on the notch and pinned to the
/// top while the window resizes around it, so window resizes only clip — they never move the
/// content, and the shape always grows out of the notch.
@MainActor
final class NotchWindowController {
    let displayID: CGDirectDisplayID
    let model: NotchViewModel
    let panel: NotchPanel

    /// Called when this panel expands, so the screen manager can close the others.
    var onExpand: ((NotchWindowController) -> Void)?

    private let activityCenter: ActivityCenter
    private let settings: SettingsStore
    private let hostingView: NotchHostingView
    private let container: NotchContainerView
    private var activityLoop: ObservationLoop?
    private var frameGeneration = 0
    private var clickMonitors: [Any] = []
    private var hotKeys: [HotKeyCenter.Token] = []
    private var hoverCloseTask: Task<Void, Never>?

    /// Extra room for the spring's overshoot while an expanding animation runs.
    private static let overshootMargin = CGSize(width: 40, height: 24)
    /// Time for the expand spring to settle before the window is trimmed to the shape.
    private static let settleDelay: Duration = .milliseconds(600)

    init(displayID: CGDirectDisplayID, geometry: NotchGeometry, registry: ModuleRegistry,
         activityCenter: ActivityCenter, settings: SettingsStore) {
        self.displayID = displayID
        self.activityCenter = activityCenter
        self.settings = settings
        model = NotchViewModel(geometry: geometry, registry: registry, settings: settings)
        panel = NotchPanel(contentRect: geometry.notchRect)
        // The hosting view lives inside a plain container rather than being the content view:
        // as a content view, NSHostingView manages the window's content-size limits, and
        // resizing the window around SwiftUI animations then loops "Update Constraints" until
        // AppKit throws.
        hostingView = NotchHostingView(rootView: NotchRootView(model: model))
        hostingView.sizingOptions = []
        container = NotchContainerView(frame: NSRect(origin: .zero, size: geometry.notchSize))
        container.canvas = hostingView
        container.canvasSize = Self.canvasSize(for: geometry)
        panel.contentView = container

        model.onOpen = { [weak self] in self?.open() }
        model.onClose = { [weak self] in self?.close() }
        container.onMouseEntered = { [weak self] in self?.mouseEntered() }
        container.onMouseExited = { [weak self] in self?.mouseExited() }

        apply(mode: .closed, activity: activityCenter.current, animated: false)
        panel.orderFrontRegardless()

        activityLoop = ObservationLoop(read: { [weak self] in _ = self?.activityCenter.current }) { [weak self] in
            guard let self else { return }
            apply(mode: model.mode, activity: activityCenter.current, animated: true)
        }
    }

    var isExpanded: Bool { model.mode == .expanded }

    func update(geometry: NotchGeometry) {
        guard geometry != model.geometry else { return }
        model.update(geometry: geometry)
        container.canvasSize = Self.canvasSize(for: geometry)
        apply(mode: model.mode, activity: model.activity, animated: false)
    }

    /// Big enough for every mode's shape, including the expand spring's overshoot.
    private static func canvasSize(for geometry: NotchGeometry) -> CGSize {
        let expanded = NotchLayout.shapeSize(mode: .expanded, notchSize: geometry.notchSize, activityWidth: nil)
        return CGSize(width: expanded.width + overshootMargin.width, height: expanded.height + overshootMargin.height)
    }

    func open(tab: ModuleID? = nil) {
        if let tab { model.select(tab) }
        guard model.mode != .expanded else { return }
        // Close other screens' panels first so their Esc/⌘N hot keys are released before
        // this panel registers the same combinations.
        onExpand?(self)
        apply(mode: .expanded, activity: activityCenter.current, animated: true)
        installCloseTriggers()
    }

    /// Hover preview. Only from the closed state; the full panel takes precedence.
    func peek() {
        guard model.mode == .closed else { return }
        apply(mode: .peek, activity: activityCenter.current, animated: true)
    }

    func close() {
        hoverCloseTask?.cancel()
        guard model.mode != .closed else { return }
        removeCloseTriggers()
        panel.endTextInput()
        apply(mode: .closed, activity: activityCenter.current, animated: true)
    }

    func toggle() {
        if isExpanded { close() } else { open() }
    }

    func tearDown() {
        activityLoop?.cancel()
        removeCloseTriggers()
        hoverCloseTask?.cancel()
        panel.orderOut(nil)
        panel.close()
    }

    // MARK: Frame management

    private func apply(mode: NotchMode, activity: LiveActivity?, animated: Bool) {
        let target = NotchLayout.shapeSize(mode: mode, notchSize: model.geometry.notchSize, activityWidth: activity?.width)
        let shown = model.shapeSize

        guard animated else {
            frameGeneration += 1
            model.apply(mode: mode, activity: activity)
            setWindowSize(target)
            panel.ignoresMouseEvents = false
            return
        }

        // Same shape (e.g. a module republished its ear content): swap content only, and
        // leave any pending trim alone so frequent republishes can't postpone it forever.
        guard mode != model.mode || target != shown else {
            model.apply(mode: mode, activity: activity)
            return
        }

        frameGeneration += 1
        let generation = frameGeneration
        if target.width > shown.width || target.height > shown.height {
            // Growing: make room for the target plus the spring's overshoot before animating.
            let current = panel.frame.size
            setWindowSize(CGSize(width: max(target.width + Self.overshootMargin.width, current.width),
                                 height: max(target.height + Self.overshootMargin.height, current.height)))
            panel.ignoresMouseEvents = false
        } else {
            // Shrinking: until the window is trimmed, its now-empty parts must not swallow
            // clicks meant for the apps below or re-trigger hover.
            panel.ignoresMouseEvents = true
        }
        withAnimation(Theme.Motion.expand) {
            model.apply(mode: mode, activity: activity)
        }
        Task { [weak self] in
            try? await Task.sleep(for: Self.settleDelay)
            guard let self, generation == frameGeneration else { return }
            setWindowSize(target)
            panel.ignoresMouseEvents = false
        }
    }

    private func setWindowSize(_ size: CGSize) {
        let frame = model.geometry.topCenteredRect(size: size)
        guard panel.frame != frame else { return }
        panel.setFrame(frame, display: true)
    }

    // MARK: Closing: click outside, Esc, tab shortcuts

    private func installCloseTriggers() {
        removeCloseTriggers()
        // Global monitors only see events aimed at other apps — exactly "outside the panel".
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) {
            clickMonitors.append(global)
        }
        // Clicks in our own other windows (e.g. another screen's panel).
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            MainActor.assumeIsolated {
                if let self, event.window !== self.panel { self.close() }
            }
            return event
        }) {
            clickMonitors.append(local)
        }

        registerHotKey(HotKeyCenter.Key.escape, HotKeyCenter.Modifier.none) { [weak self] in self?.close() }
        for (index, key) in HotKeyCenter.Key.digits.enumerated() {
            registerHotKey(key, HotKeyCenter.Modifier.command) { [weak self] in
                guard let self else { return }
                let order = model.registry.tabOrder
                if index < order.count { model.select(order[index]) }
            }
        }
    }

    private func registerHotKey(_ key: UInt32, _ modifiers: UInt32, handler: @escaping () -> Void) {
        if let token = HotKeyCenter.shared.register(keyCode: key, modifiers: modifiers, handler: handler) {
            hotKeys.append(token)
        } else {
            Logger.app.error("Hot key \(key) (modifiers \(modifiers)) is already taken")
        }
    }

    private func removeCloseTriggers() {
        clickMonitors.forEach(NSEvent.removeMonitor)
        clickMonitors.removeAll()
        hotKeys.forEach(HotKeyCenter.shared.unregister)
        hotKeys.removeAll()
    }

    // MARK: Hover

    /// Hovering the closed notch shows the peek after a short intent delay (so sweeping the
    /// mouse across the menu bar doesn't trigger it), or the full panel with "Open on hover".
    private func mouseEntered() {
        hoverCloseTask?.cancel()
        guard model.mode == .closed else { return }
        hoverCloseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Theme.Motion.peekDelay))
            guard let self, !Task.isCancelled, model.mode == .closed else { return }
            if settings.openOnHover { open() } else { peek() }
        }
    }

    /// Leaving collapses a peek, and a hover-opened panel ("Open on hover"); a panel opened
    /// by clicking stays until a click outside or Esc.
    private func mouseExited() {
        hoverCloseTask?.cancel()
        let collapses = model.mode == .peek || (model.mode == .expanded && settings.openOnHover)
        guard collapses else { return }
        hoverCloseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Theme.Motion.collapseDelayHover))
            guard !Task.isCancelled else { return }
            self?.close()
        }
    }
}

/// Hosting view that accepts the first click (the panel is never key).
final class NotchHostingView: NSHostingView<NotchRootView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Panel content view. Keeps the SwiftUI canvas at a fixed size, horizontally centered and
/// pinned to the top, whatever the window size; reports hover through an `NSTrackingArea`
/// instead of polling the mouse.
final class NotchContainerView: NSView {
    var onMouseEntered: (() -> Void)?
    var onMouseExited: (() -> Void)?

    var canvas: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let canvas {
                canvas.autoresizingMask = []
                addSubview(canvas)
            }
            layoutCanvas()
        }
    }

    var canvasSize: CGSize = .zero {
        didSet { layoutCanvas() }
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        layoutCanvas()
    }

    private func layoutCanvas() {
        // Non-flipped view: y grows upward, so the top edge is at bounds.maxY.
        canvas?.frame = CGRect(x: (bounds.width - canvasSize.width) / 2,
                               y: bounds.height - canvasSize.height,
                               width: canvasSize.width, height: canvasSize.height)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onMouseEntered?() }
    override func mouseExited(with event: NSEvent) { onMouseExited?() }
}
