import SwiftUI

@main
struct NotchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // The full Settings window arrives in M9; the in-panel Settings page covers v1.
        Settings { EmptyView() }
    }
}
