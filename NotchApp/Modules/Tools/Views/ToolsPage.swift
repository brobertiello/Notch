import SwiftUI

/// Tools tab (SPEC §2.2): Pomodoro · To-do · Clipboard, three equal columns.
struct ToolsPage: View {
    let timer: PomodoroTimer
    let todos: TodoStore
    let clipboard: ClipboardHistory
    /// Global shortcut that opens this page, shown in the Clipboard header ("Fn V").
    let clipboardShortcut: String

    var body: some View {
        GeometryReader { proxy in
            let columnWidth = max(0, (proxy.size.width - 2 * Theme.Spacing.lg) / 3)
            HStack(spacing: Theme.Spacing.lg) {
                PomodoroPanel(timer: timer)
                    .frame(width: columnWidth)
                TodoPanel(store: todos)
                    .frame(width: columnWidth)
                ClipboardPanel(history: clipboard, shortcut: clipboardShortcut)
                    .frame(width: columnWidth)
            }
        }
    }
}
