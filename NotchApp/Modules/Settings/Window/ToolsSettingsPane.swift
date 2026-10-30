import SwiftUI

/// Settings › Tools: Pomodoro sound, the to-do list's Reminders sync, clipboard history.
struct ToolsSettingsPane: View {
    @Bindable var clipboard: ClipboardHistory
    @Bindable var todos: TodoStore

    @AppStorage(ToolsModule.soundKey) private var pomodoroSound = true
    @State private var confirmClear = false
    @AppStorage(ClipboardHistory.plainTextKey) private var plainText = false

    var body: some View {
        Form {
            Section("Pomodoro") {
                Toggle("Play a sound when a phase ends", isOn: $pomodoroSound)
            }

            Section {
                Toggle("Sync with Reminders", isOn: $todos.syncsWithReminders)
                if todos.syncsWithReminders {
                    switch todos.reminders.status {
                    case .connected:
                        Picker("List", selection: Binding(get: { todos.reminders.listID ?? "" },
                                                          set: { todos.reminders.selectList($0) })) {
                            ForEach(todos.reminders.lists) { Text($0.title).tag($0.id) }
                        }
                    case .asking:
                        Text("Waiting for access to Reminders…").foregroundStyle(.secondary)
                    case .denied:
                        LabeledContent("Notch can't see your reminders") {
                            Button("Open Privacy Settings…") {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!)
                            }
                        }
                    case .failed(let message):
                        Text(message).foregroundStyle(.secondary)
                    case .off:
                        EmptyView()
                    }
                }
            } header: {
                Text("To-do")
            } footer: {
                Text("Synced, the to-do list lives in a Reminders list (“\(RemindersSync.defaultListName)” unless you pick another), so it's the same on your iPhone. Tasks you check off show until the end of the day.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Pause history", isOn: $clipboard.isPaused)
                Toggle("Always paste as plain text", isOn: $plainText)
                LabeledContent("Saved items", value: "\(clipboard.items.count)")
                Button("Clear History…", role: .destructive) { confirmClear = true }
                    .disabled(clipboard.items.isEmpty)
                    .confirmationDialog("Clear clipboard history?", isPresented: $confirmClear) {
                        Button("Clear History", role: .destructive) { clipboard.clear() }
                    } message: {
                        Text("Pinned items are kept. This can’t be undone.")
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
