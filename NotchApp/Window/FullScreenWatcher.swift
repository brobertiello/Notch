import AppKit
import CoreGraphics

/// Which displays are showing a full-screen app (SPEC §3: hide over full-screen apps).
/// Event-driven: re-checks when the active space or the frontmost app changes. Reads only window
/// bounds from the window server (no screen-recording permission involved).
@MainActor
final class FullScreenWatcher {
    var onChange: ((Set<CGDirectDisplayID>) -> Void)?
    private(set) var fullScreenDisplays: Set<CGDirectDisplayID> = []
    private var observers: [NSObjectProtocol] = []

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleChecks() }
            })
        }
        check()
    }

    /// Space transitions animate: check once they've usually settled, and again after slower ones.
    private func scheduleChecks() {
        for delay in [0.35, 1.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated { self?.check() }
            }
        }
    }

    func stop() {
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        if !fullScreenDisplays.isEmpty {
            fullScreenDisplays = []
            onChange?([])
        }
    }

    /// Any app's on-screen, normal-layer window covering a display counts (not just the frontmost
    /// app's: clicking into an app on another display mustn't bring the notch back over a video).
    func check() {
        let ownPID = getpid()
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let frontWindows = info.compactMap { window -> CGRect? in
            guard (window[kCGWindowOwnerPID as String] as? Int32) != ownPID,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat] else { return nil }
            return CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0, width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
        }
        let displays = NSScreen.screens.compactMap(\.displayID)
        let full = Set(displays.filter { Self.isFullScreen(windowBounds: frontWindows, displayBounds: CGDisplayBounds($0)) })
        guard full != fullScreenDisplays else { return }
        fullScreenDisplays = full
        onChange?(full)
    }

    /// Pure: a window covers the display to within a point (CG global coordinates, top-left origin).
    nonisolated static func isFullScreen(windowBounds: [CGRect], displayBounds: CGRect) -> Bool {
        windowBounds.contains { w in
            abs(w.minX - displayBounds.minX) <= 1 && abs(w.minY - displayBounds.minY) <= 1
                && abs(w.width - displayBounds.width) <= 1 && abs(w.height - displayBounds.height) <= 1
        }
    }
}
