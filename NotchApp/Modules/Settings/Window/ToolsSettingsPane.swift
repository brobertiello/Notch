import SwiftUI

/// Settings › Tools: Pomodoro sound and clipboard history.
struct ToolsSettingsPane: View {
    @Bindable var clipboard: ClipboardHistory

    @AppStorage(ToolsModule.soundKey) private var pomodoroSound = true
    @State private var confirmClear = false

    var body: some View {
        Form {
            Section("Pomodoro") {
                Toggle("Play a sound when a phase ends", isOn: $pomodoroSound)
            }

            Section {
                Toggle("Pause history", isOn: $clipboard.isPaused)
                LabeledContent("Saved items", value: "\(clipboard.items.count)")
                Button("Clear History…", role: .destructive) { confirmClear = true }
                    .disabled(clipboard.items.isEmpty)
                    .confirmationDialog("Clear clipboard history?", isPresented: $confirmClear) {
                        Button("Clear History", role: .destructive) { clipboard.clear() }
                    } message: {
                        Text("This can’t be undone.")
                    }
            } header: {
                Text("Clipboard history")
            } footer: {
                Text("Copies from password managers, and anything an app marks as concealed or temporary, are never stored. Open the history with \(ToolsModule.clipboardShortcutLabel).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
