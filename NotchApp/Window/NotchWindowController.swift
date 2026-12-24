import AppKit
import os
import SwiftUI

/// Owns one screen's notch panel. Every mode/activity change goes through `apply`, which
/// keeps the window frame equal to the visible shape so clicks outside it reach the apps
/// underneath: the window grows *before* an expanding animation and shrinks *with* a
/// collapsing one, frame by frame, so the hitbox never outlasts what's on screen.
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
    /// Set while a shrinking animation runs: the size the window is trimmed down toward.
    private var shrinkTarget: CGSize?
    private var clickMonitors: [Any] = []
    private var hotKeys: [HotKeyCenter.Token] = []
    /// Arrows, Return, Space, Delete, P while the Shelf or Tools page shows (see `syncPanelKeys`).
    private var navigationKeys: [HotKeyCenter.Token] = []
    /// ⌘F, ⌘G, zoom while the Web page shows (see `syncPanelKeys`).
    private var pageShortcutKeys: [HotKeyCenter.Token] = []
    private var tabLoop: ObservationLoop?
    /// The panel opened by hovering ("Open on hover"): no keys are taken from the front app.
    private var openedByHover = false
    private var hoverCloseTask: Task<Void, Never>?
    /// A menu from the panel (Web bookmarks, a context menu) is open; it can reach past the
    /// panel's edge, and moving onto it mustn't collapse a hover-opened panel.
    private var isTrackingMenu = false
    private var menuObservers: [NSObjectProtocol] = []
    private var dragCollapseTask: Task<Void, Never>?
    private var swipeTracker = SwipeTracker()
    /// Set when a swipe closed the panel: the pointer is still over the notch, and it mustn't
    /// fall back to the hover peek until it leaves.
    private var suppressHoverPeek = false
    /// Drag pasteboard change count at the last outside mouse-down (see installCloseTriggers).
    private var dragCountAtMouseDown: Int?
    private var escapeHotKey: HotKeyCenter.Token?
    /// When the panel last expanded (a fast double-click on the notch mustn't reopen-then-close).
    private var expandedAt = Date.distantPast
    private static let dragExitGrace: Duration = .milliseconds(150)
    private static let notchClickGrace: TimeInterval = 0.5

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
        model.onPresentedSize = { [weak self] in self?.presentedSizeChanged($0) }
        model.onNotchClick = { [weak self] in
            // The second click of a double-click that opened the panel isn't a close.
            guard let self, Date().timeIntervalSince(expandedAt) > Self.notchClickGrace else { return }
            close()
        }
        container.onMouseEntered = { [weak self] in self?.mouseEntered() }
        container.onScroll = { [weak self] in self?.scrolled($0) ?? false }
        container.onMouseExited = { [weak self] in self?.mouseExited() }
        menuObservers = [
            NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.menuTrackingChanged(true) }
            },
            NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.menuTrackingChanged(false) }
            },
        ]
        panel.onTextInputChange = { [weak self] editing in self?.textInputChanged(editing) }
        container.registerForDraggedTypes([.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
        container.onDragEntered = { [weak self] in self?.dragEntered($0) ?? [] }
        container.onDragUpdated = { [weak self] in self?.dragUpdated($0) ?? [] }
        container.onDragExited = { [weak self] in self?.dragExited() }
        container.onDragEnded = { [weak self] in self?.dragEnded() }
        container.onDrop = { [weak self] in self?.performDrop($0) ?? false }

        apply(mode: .closed, activity: activityCenter.current, animated: false)
        panel.orderFrontRegardless()

        activityLoop = ObservationLoop(read: { [weak self] in _ = self?.activityCenter.current }) { [weak self] in
            guard let self else { return }
            apply(mode: model.mode, activity: activityCenter.current, animated: true)
        }
        tabLoop = ObservationLoop(read: { [weak self] in _ = self?.model.visibleTab }) { [weak self] in
            self?.syncPanelKeys()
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
        open(tab: tab, byHover: false)
    }

    private func open(tab: ModuleID?, byHover: Bool) {
        // Hidden over a full-screen app: opening invisibly would swallow Esc/⌘N there.
        guard !isHidden else { return }
        if let tab { model.select(tab) }
        guard model.mode != .expanded else { return }
        // Close other screens' panels first so their Esc/⌘N hot keys are released before
        // this panel registers the same combinations.
        onExpand?(self)
        expandedAt = Date()
        apply(mode: .expanded, activity: activityCenter.current, animated: true)
        installCloseTriggers()
        // After installing: installCloseTriggers starts from a clean slate, which clears this.
        openedByHover = byHover
        syncPanelKeys()
        // VoiceOver can only reach a key window; for its users the panel takes focus on open.
        if NSWorkspace.shared.isVoiceOverEnabled {
            panel.beginTextInput()
            NSAccessibility.post(element: panel, notification: .focusedUIElementChanged)
        }
    }

    /// Hover preview. Only from the closed state; the full panel takes precedence.
    func peek() {
        guard model.mode == .closed, !isHidden else { return }
        apply(mode: .peek, activity: activityCenter.current, animated: true)
    }

    func close() {
        hoverCloseTask?.cancel()
        guard model.mode != .closed else { return }
        removeCloseTriggers()
        panel.endTextInput()
        apply(mode: .closed, activity: activityCenter.current, animated: true)
    }

    /// Hidden over a full-screen app: the panel is ordered out (and closed if it was open).
    func setHidden(_ hidden: Bool) {
        guard hidden != isHidden else { return }
        isHidden = hidden
        if hidden {
            close()
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
        }
    }

    private(set) var isHidden = false

    func toggle() {
        if isExpanded { close() } else { open() }
    }

    func tearDown() {
        // Close first (no animation) so the open page's onDisappear/dismantle run: the camera
        // stops and the web view is parked rather than left in a dead panel.
        if model.mode != .closed {
            removeCloseTriggers()
            panel.endTextInput()
            apply(mode: .closed, activity: activityCenter.current, animated: false)
            hostingView.layoutSubtreeIfNeeded()
        }
        activityLoop?.cancel()
        tabLoop?.cancel()
        menuObservers.forEach(NotificationCenter.default.removeObserver)
        menuObservers = []
        removeCloseTriggers()
        hoverCloseTask?.cancel()
        dragCollapseTask?.cancel()
        panel.orderOut(nil)
        panel.close()
    }

    // MARK: Frame management

    private func apply(mode: NotchMode, activity: LiveActivity?, animated: Bool) {
        let target = NotchLayout.shapeSize(mode: mode, notchSize: model.geometry.notchSize, activityWidth: activity?.width)
        let shown = model.shapeSize

        guard animated else {
            frameGeneration += 1
            shrinkTarget = nil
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
        // Any shrinking dimension uses the non-overshooting collapse, so the shape never dips
        // under its closed size and uncovers the hardware notch.
        let shrinks = target.width < shown.width || target.height < shown.height
        if target.width > shown.width || target.height > shown.height {
            // Growing: make room for the target plus the spring's overshoot before animating.
            let current = panel.frame.size
            setWindowSize(CGSize(width: max(target.width + Self.overshootMargin.width, current.width),
                                 height: max(target.height + Self.overshootMargin.height, current.height)))
            panel.ignoresMouseEvents = false
            shrinkTarget = nil
        } else {
            // Shrinking: the window follows the shape down frame by frame (presentedSizeChanged),
            // so the hitbox is always what's on screen — the empty space it leaves neither
            // swallows clicks meant for the apps below nor holds hover.
            shrinkTarget = target
        }
        withAnimation(shrinks ? Theme.Motion.collapse : Theme.Motion.expand) {
            model.apply(mode: mode, activity: activity)
        }
        Task { [weak self] in
            try? await Task.sleep(for: Self.settleDelay)
            guard let self, generation == frameGeneration else { return }
            shrinkTarget = nil
            setWindowSize(target)
            panel.ignoresMouseEvents = false
        }
    }

    /// While shrinking, trims the window to the shape's drawn size. Never below the target and
    /// never larger than the window already is.
    private func presentedSizeChanged(_ size: CGSize) {
        guard let target = shrinkTarget else { return }
        let generation = frameGeneration
        let fitted = CGSize(width: max(size.width, target.width).rounded(.up),
                            height: max(size.height, target.height).rounded(.up))
        // Out of SwiftUI's update pass: resizing the window inside it loops "Update Constraints".
        DispatchQueue.main.async { [weak self] in
            guard let self, generation == frameGeneration, shrinkTarget != nil else { return }
            let current = panel.frame.size
            let next = CGSize(width: min(fitted.width, current.width), height: min(fitted.height, current.height))
            if next != current { setWindowSize(next) }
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
        // A left click closes on mouse-up, and only if no drag started in between: pressing in
        // Finder to drag a file onto the open panel must not close it first.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown], handler: { [weak self] event in
            let type = event.type
            let dragCount = NSPasteboard(name: .drag).changeCount
            MainActor.assumeIsolated {
                guard let self else { return }
                switch type {
                case .leftMouseDown: self.dragCountAtMouseDown = dragCount
                case .leftMouseUp: if dragCount == self.dragCountAtMouseDown { self.close() }
                default: self.close()
                }
            }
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

        registerEscape()
        for (index, key) in HotKeyCenter.Key.digits.enumerated() {
            registerHotKey(key, HotKeyCenter.Modifier.command) { [weak self] in
                guard let self else { return }
                let order = model.registry.tabOrder
                guard index < order.count else { return }
                panel.endTextInput() // the field is going away with its tab
                model.select(order[index])
            }
        }
    }

    private func registerEscape() {
        guard escapeHotKey == nil else { return }
        escapeHotKey = HotKeyCenter.shared.register(keyCode: HotKeyCenter.Key.escape, modifiers: HotKeyCenter.Modifier.none) { [weak self] in
            self?.close()
        }
    }

    /// While a field is edited, Esc goes to the field (input-method candidates, end editing);
    /// the global Esc-closes-panel hot key comes back afterwards.
    private func textInputChanged(_ editing: Bool) {
        if editing {
            if let escapeHotKey { HotKeyCenter.shared.unregister(escapeHotKey) }
            escapeHotKey = nil
        } else if model.mode == .expanded {
            registerEscape()
        }
        syncPanelKeys()
    }

    private typealias KeyBinding = (key: UInt32, modifiers: UInt32, command: PageCommand)

    private static let navigationBindings: [KeyBinding] = {
        let none = HotKeyCenter.Modifier.none
        return [
            (HotKeyCenter.Key.left, none, .moveLeft), (HotKeyCenter.Key.right, none, .moveRight),
            (HotKeyCenter.Key.up, none, .moveUp), (HotKeyCenter.Key.down, none, .moveDown),
            (HotKeyCenter.Key.returnKey, none, .activate), (HotKeyCenter.Key.returnKey, HotKeyCenter.Modifier.option, .alternate),
            (HotKeyCenter.Key.spaceBar, none, .preview), (HotKeyCenter.Key.delete, none, .delete), (HotKeyCenter.Key.p, none, .pin),
        ]
    }()

    private static let pageShortcutBindings: [KeyBinding] = {
        let command = HotKeyCenter.Modifier.command, shift = HotKeyCenter.Modifier.shift
        return [
            (HotKeyCenter.Key.f, command, .find), (HotKeyCenter.Key.g, command, .findNext),
            (HotKeyCenter.Key.g, command | shift, .findPrevious), (HotKeyCenter.Key.equal, command, .zoomIn),
            (HotKeyCenter.Key.minus, command, .zoomOut), (HotKeyCenter.Key.zero, command, .actualSize),
        ]
    }()

    /// Hot keys are global, so the panel holds each group only while it means something on the
    /// visible page (`PanelKeyPolicy`); everything else stays with the front app.
    private func syncPanelKeys() {
        let wanted = PanelKeyPolicy.keys(mode: model.mode, openedByHover: openedByHover,
                                         isEditing: panel.wantsKeyForTextInput, visibleTab: model.visibleTab)
        sync(&navigationKeys, wanted: wanted.contains(.navigation), bindings: Self.navigationBindings)
        sync(&pageShortcutKeys, wanted: wanted.contains(.pageShortcuts), bindings: Self.pageShortcutBindings)
    }

    private func sync(_ tokens: inout [HotKeyCenter.Token], wanted: Bool, bindings: [KeyBinding]) {
        if !wanted {
            tokens.forEach(HotKeyCenter.shared.unregister)
            tokens.removeAll()
            return
        }
        guard tokens.isEmpty else { return }
        for binding in bindings {
            if let token = HotKeyCenter.shared.register(keyCode: binding.key, modifiers: binding.modifiers, handler: {
                NotificationCenter.default.post(name: NotchCommands.page, object: binding.command)
            }) {
                tokens.append(token)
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
        navigationKeys.forEach(HotKeyCenter.shared.unregister)
        navigationKeys.removeAll()
        pageShortcutKeys.forEach(HotKeyCenter.shared.unregister)
        pageShortcutKeys.removeAll()
        openedByHover = false
        clickMonitors.forEach(NSEvent.removeMonitor)
        clickMonitors.removeAll()
        hotKeys.forEach(HotKeyCenter.shared.unregister)
        hotKeys.removeAll()
        if let escapeHotKey { HotKeyCenter.shared.unregister(escapeHotKey) }
        escapeHotKey = nil
    }

    // MARK: File drag target

    /// Dragging files over the closed notch (or peek) turns it into the two-zone drag target;
    /// over the open panel, files drop straight onto the Shelf.
    private func dragEntered(_ info: NSDraggingInfo) -> NSDragOperation {
        // draggingSource is non-nil only for drags from inside Notch (e.g. a shelf tile).
        guard info.draggingSource == nil, dropHandler != nil, Self.hasFiles(info) else { return [] }
        dragCollapseTask?.cancel()
        hoverCloseTask?.cancel()
        model.dragZones = DropZone.zones(for: Self.fileURLs(in: info), hasPromises: !Self.filePromises(in: info).isEmpty)
        switch model.mode {
        case .expanded:
            return .copy
        case .closed, .peek:
            apply(mode: .dragTarget, activity: activityCenter.current, animated: true)
        case .dragTarget:
            break
        }
        return updateDropZone(info)
    }


    private func dragUpdated(_ info: NSDraggingInfo) -> NSDragOperation {
        guard info.draggingSource == nil, dropHandler != nil, Self.hasFiles(info) else { return [] }
        switch model.mode {
        case .expanded:
            return .copy
        case .closed, .peek:
            // Back over a target that started collapsing: grow it again.
            dragCollapseTask?.cancel()
            apply(mode: .dragTarget, activity: activityCenter.current, animated: true)
        case .dragTarget:
            dragCollapseTask?.cancel()
        }
        return updateDropZone(info)
    }

    /// The zones split the shape's width evenly, left to right (the window is centered on the notch).
    private func updateDropZone(_ info: NSDraggingInfo) -> NSDragOperation {
        let point = container.convert(info.draggingLocation, from: nil)
        let width = NotchLayout.shapeSize(mode: .dragTarget, notchSize: model.geometry.notchSize, activityWidth: nil).width
        let zone = DropZone.zone(atX: point.x - (container.bounds.midX - width / 2), width: width, in: model.dragZones) ?? .keepOnShelf
        if model.dragZone != zone {
            model.dragZone = zone
            tick()
        }
        return .copy
    }

    /// Debounced: the window resizing under the cursor can report a spurious exit.
    private func dragExited() {
        model.dragZone = nil
        guard model.mode == .dragTarget else { return }
        dragCollapseTask?.cancel()
        dragCollapseTask = Task { [weak self] in
            try? await Task.sleep(for: Self.dragExitGrace)
            guard !Task.isCancelled else { return }
            self?.endDragTarget()
        }
    }

    /// The drag finished somewhere (dropped elsewhere, or cancelled with Esc).
    private func dragEnded() {
        if model.mode == .dragTarget { endDragTarget() }
    }

    private func performDrop(_ info: NSDraggingInfo) -> Bool {
        let urls = Self.fileURLs(in: info)
        let promises = Self.filePromises(in: info)
        guard !urls.isEmpty || !promises.isEmpty, let handler = dropHandler else {
            endDragTarget()
            return false
        }
        let zone: DropZone = model.mode == .expanded ? .keepOnShelf : (model.dragZone ?? .keepOnShelf)
        if model.mode == .expanded { model.select(.shelf) } else { endDragTarget() }

        let deliver: ([URL], Bool) -> Void = { [weak handler] files, staged in
            guard !files.isEmpty else { return }
            switch zone {
            case .keepOnShelf: handler?.keep(files, moving: staged)
            case .airDrop: handler?.airDrop(files)
            case .zip: handler?.zip(files)
            case .toJPEG, .compressVideo: handler?.convert(files, to: zone)
            }
        }
        deliver(urls, false)
        // Promised files (Mail attachments, Photos, browser images) are written to a staging
        // folder first, then moved onto the shelf.
        if !promises.isEmpty {
            let staging = FileManager.default.temporaryDirectory
                .appendingPathComponent("NotchIncoming/\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            for promise in promises {
                promise.receivePromisedFiles(atDestination: staging, options: [:], operationQueue: Self.promiseQueue) { url, error in
                    guard error == nil else { return }
                    DispatchQueue.main.async { MainActor.assumeIsolated { deliver([url], true) } }
                }
            }
        }
        return true
    }

    private static let promiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        return queue
    }()

    #if DEBUG
    /// Shows the drag target as if a file drag were over `zone` (nil = end), for screenshots.
    func debugShowDragTarget(_ zone: DropZone?) {
        guard let zone else { return endDragTarget() }
        model.dragZones = [.keepOnShelf, .airDrop, .zip, .toJPEG]
        if model.mode != .dragTarget { apply(mode: .dragTarget, activity: activityCenter.current, animated: true) }
        model.dragZone = zone
    }
    #endif

    private func endDragTarget() {
        dragCollapseTask?.cancel()
        model.dragZone = nil
        if model.mode == .dragTarget {
            apply(mode: .closed, activity: activityCenter.current, animated: true)
        }
    }

    /// The enabled module that accepts dropped files (the Shelf), if any.
    private var dropHandler: FileDropHandling? {
        model.registry.enabledModules.lazy.compactMap { $0 as? FileDropHandling }.first
    }

    private static func fileURLs(in info: NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        // Finder can hand over file reference URLs (file:///.file/id=…); resolve them to paths.
        return urls.map { ($0 as NSURL).filePathURL ?? $0 }
    }

    private static func filePromises(in info: NSDraggingInfo) -> [NSFilePromiseReceiver] {
        info.draggingPasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver] ?? []
    }

    private static func hasFiles(_ info: NSDraggingInfo) -> Bool {
        info.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            || info.draggingPasteboard.canReadObject(forClasses: [NSFilePromiseReceiver.self], options: nil)
    }

    // MARK: Swipes

    /// Two-finger swipes the page didn't scroll: down opens, up closes (over the tab bar when the
    /// panel is open), left/right go to the closed notch's activity. Returns true when the event was used.
    private func scrolled(_ event: NSEvent) -> Bool {
        guard settings.trackpadSwipes, !isHidden else { return false }
        guard let direction = swipeTracker.feed(event) else { return model.mode != .expanded && event.hasPreciseScrollingDeltas }
        var acted = false
        switch (model.mode, direction) {
        case (.closed, .down), (.peek, .down):
            open()
            acted = true
        case (.peek, .up):
            closeBySwipe()
            acted = true
        case (.expanded, .up) where isOverTabBar(event):
            closeBySwipe()
            acted = true
        case (.closed, .left), (.closed, .right), (.peek, .left), (.peek, .right):
            acted = activityCenter.current?.onSwipe?(direction) ?? false
        default:
            break
        }
        if acted { tick() }
        return acted || model.mode != .expanded
    }

    private func tick() {
        if settings.hapticFeedback { Haptics.tick() }
    }

    private func closeBySwipe() {
        suppressHoverPeek = true
        close()
    }

    /// The top row of the open panel (tabs and the gear); the shape's top is the canvas's top.
    private func isOverTabBar(_ event: NSEvent) -> Bool {
        let point = container.convert(event.locationInWindow, from: nil)
        return point.y >= container.bounds.maxY - Theme.Size.headerHeight
    }

    // MARK: Hover

    /// Hovering the closed notch shows the peek after a short intent delay (so sweeping the
    /// mouse across the menu bar doesn't trigger it), or the full panel with "Open on hover".
    private func mouseEntered() {
        hoverCloseTask?.cancel()
        guard model.mode == .closed, !suppressHoverPeek else { return }
        hoverCloseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Theme.Motion.peekDelay))
            guard let self, !Task.isCancelled, model.mode == .closed else { return }
            if settings.openOnHover {
                open(tab: nil, byHover: true)
            } else {
                peek()
            }
        }
    }

    /// Leaving collapses a peek, and a hover-opened panel ("Open on hover"); a panel opened
    /// by clicking stays until a click outside or Esc.
    private func mouseExited() {
        hoverCloseTask?.cancel()
        suppressHoverPeek = false
        // Never collapse under someone who is typing, or using a menu.
        guard !panel.wantsKeyForTextInput, !isTrackingMenu else { return }
        let collapses = model.mode == .peek || (model.mode == .expanded && settings.openOnHover)
        guard collapses else { return }
        hoverCloseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Theme.Motion.collapseDelayHover))
            guard !Task.isCancelled else { return }
            self?.close()
        }
    }

    private func menuTrackingChanged(_ tracking: Bool) {
        isTrackingMenu = tracking
        if tracking {
            hoverCloseTask?.cancel()
        } else if !panel.frame.contains(NSEvent.mouseLocation) {
            // The mouse left while the menu was up; collapse now as it would have then.
            mouseExited()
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

    /// Scrolls nothing inside the panel took (SwiftUI scroll views and the web view keep theirs).
    var onScroll: ((NSEvent) -> Bool)?
    override func scrollWheel(with event: NSEvent) {
        if onScroll?(event) != true { super.scrollWheel(with: event) }
    }
    override func mouseExited(with event: NSEvent) { onMouseExited?() }

    // MARK: File drops (forwarded to the controller)

    var onDragEntered: ((NSDraggingInfo) -> NSDragOperation)?
    var onDragUpdated: ((NSDraggingInfo) -> NSDragOperation)?
    var onDragExited: (() -> Void)?
    var onDragEnded: (() -> Void)?
    var onDrop: ((NSDraggingInfo) -> Bool)?

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { onDragEntered?(sender) ?? [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { onDragUpdated?(sender) ?? [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { onDragExited?() }
    override func draggingEnded(_ sender: NSDraggingInfo) { onDragEnded?() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { onDrop?(sender) ?? false }
}
