import SwiftUI

/// Settings › Shortcuts: the global show/hide key, plus the fixed shortcuts for reference.
struct ShortcutsSettingsPane: View {
    @Bindable var settings: SettingsStore

    var body: some View {
        Form {
            Section {
                Picker("Show/hide the notch", selection: $settings.toggleShortcut) {
                    ForEach(ToggleShortcut.allCases, id: \.self) { shortcut in
                        Text(shortcut.label).tag(shortcut)
                    }
                }
            } header: {
                Text("Global")
            } footer: {
                if let error = settings.toggleShortcutError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                } else {
                    Text("Works from any app. No permission needed.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Built in") {
                LabeledContent("Clipboard history", value: ToolsModule.clipboardShortcutLabel)
                LabeledContent("Close the panel", value: "Esc")
                LabeledContent("Switch tabs", value: "⌘1–⌘8")
                LabeledContent("Close by clicking", value: "Click the notch")
            }
        }
        .formStyle(.grouped)
    }
}
