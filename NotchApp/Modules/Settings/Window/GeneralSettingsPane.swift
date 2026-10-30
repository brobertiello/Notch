import SwiftUI

/// Settings › General: notch behavior switches.
struct GeneralSettingsPane: View {
    @Bindable var settings: SettingsStore

    var body: some View {
        Form {
            Section {
                Toggle("Open full panel on hover (otherwise peek)", isOn: $settings.openOnHover)
                Toggle("Hide over full-screen apps", isOn: $settings.hideOverFullScreen)
                Toggle("Show on external displays", isOn: $settings.showOnExternalDisplays)
            } header: {
                Text("Behavior")
            }
            Section {
                Toggle("Two-finger swipes over the notch", isOn: $settings.trackpadSwipes)
                Toggle("Haptic feedback", isOn: $settings.hapticFeedback)
            } header: {
                Text("Trackpad")
            } footer: {
                Text("Swipe down to open, up to close, left or right over music for the previous or next track (±10 s for the Web page).")
            }
            NotchAlignmentSection(settings: settings)
            Section("Startup") {
                Toggle("Launch at login", isOn: Binding(get: { settings.launchAtLogin },
                                                         set: { settings.setLaunchAtLogin($0) }))
            }
        }
        .formStyle(.grouped)
    }
}
