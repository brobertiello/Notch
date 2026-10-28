import SwiftUI

/// Persistent mini browser (SPEC §2.2 Web). The web view is created the first time the page is
/// shown, kept alive (parked off-screen) while the notch is closed, and released when the module
/// is disabled.
@MainActor
final class WebModule: NotchModule {
    let id = ModuleID.web
    let title = "Web"
    let icon = "globe"
    let summary = "Persistent mini browser"
    let tabSide = TabSide.right

    let browser = WebBrowser()

    func start() {}

    func stop() { browser.stop() }

    func pageView() -> AnyView {
        AnyView(WebPage(browser: browser).onAppear { [browser] in browser.start() })
    }
}
