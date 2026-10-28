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
            NotchAlignmentSection(settings: settings)
            Section("Startup") {
                Toggle("Launch at login", isOn: Binding(get: { settings.launchAtLogin },
                                                         set: { settings.setLaunchAtLogin($0) }))
            }
        }
        .formStyle(.grouped)
    }
}
