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

    init(inApp: InAppPlayback) {
        browser = WebBrowser(playback: inApp)
    }

    func start() {}

    func stop() { browser.stop() }

    func pageView() -> AnyView {
        AnyView(WebPage(browser: browser).onAppear { [browser] in browser.start() })
    }
}
