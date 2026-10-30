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
                Picker("Meeting heads-up", selection: $settings.meetingAlertMinutes) {
                    Text("Off").tag(0)
                    ForEach([1, 2, 5, 10, 15], id: \.self) { Text("\($0) min before").tag($0) }
                }
                Toggle("Charging and low battery", isOn: $settings.batteryAlerts)
                Toggle("AirPods and headphones connecting", isOn: $settings.airPodsAlerts)
                Toggle("Memory pressure and busy apps", isOn: $settings.systemAlerts)
            } header: {
                Text("Alerts")
            } footer: {
                Text("Shown in the closed notch. Battery, headphone and system alerts come from the System module and stop when it's off.")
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
