import SwiftUI

/// Persistent mini browser (SPEC §2.2 Web). Tabs are created the first time the page is shown,
/// kept alive (parked off-screen) while the notch is closed, and released — with the content
/// blocker's work — when the module is disabled.
@MainActor
final class WebModule: NotchModule {
    let id = ModuleID.web
    let title = "Web"
    let icon = "globe"
    let summary = "Persistent mini browser"
    let tabSide = TabSide.right

    let browser: WebBrowser
    /// A speaker while a tab plays audio.
    var tabIndicator: TabIndicator? {
        guard let state = browser.playback.state, state.isPlaying, !state.isMuted else { return nil }
        return .symbol("speaker.wave.2.fill")
    }

    init(inApp: InAppPlayback) {
        browser = WebBrowser(playback: inApp)
    }

    var activity: ModuleActivity? {
        let count = browser.tabs.count
        guard count > 0 else { return ModuleActivity(detail: "Not opened yet", level: .idle) }
        let tabs = count == 1 ? "1 tab" : "\(count) tabs"
        if let state = browser.playback.state, state.isPlaying {
            return ModuleActivity(detail: "\(tabs) · \(state.hasVideo ? "video" : "audio") playing in the background", level: .active,
                                  action: ("Pause", { [browser] in browser.togglePlayback() }))
        }
        return ModuleActivity(detail: "\(tabs) · parked while hidden", level: .background)
    }

    func start() {}

    func stop() { browser.stop() }

    func pageView() -> AnyView {
        AnyView(WebPage(browser: browser).onAppear { [browser] in browser.start() })
    }
}
