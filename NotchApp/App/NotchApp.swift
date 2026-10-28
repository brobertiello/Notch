import SwiftUI

@main
struct NotchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // A SwiftUI app needs a scene; the real Settings window is SettingsWindowController.
        // Route the standard Settings command (⌘,) there instead of this empty scene.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") { NotchCommands.openSettingsWindow() }
                        .keyboardShortcut(",")
                }
            }
    }
}
