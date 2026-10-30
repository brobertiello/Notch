import SwiftUI

/// Tools tab (SPEC §2.2): Pomodoro · To-do · Clipboard, three equal columns.
struct ToolsPage: View {
    let timer: PomodoroTimer
    let todos: TodoStore
    let clipboard: ClipboardHistory
    /// Global shortcut that opens this page, shown in the Clipboard header ("Fn V").
    let clipboardShortcut: String

    /// Keyboard: ↑↓ walk the active list, ←→ switch between To-do and Clipboard.
    private enum ActiveList { case todo, clipboard }
    @State private var activeList = ActiveList.clipboard
    @State private var focusedTodo: UUID?
    @State private var focusedClip: UUID?

    var body: some View {
        GeometryReader { proxy in
            let columnWidth = max(0, (proxy.size.width - 2 * Theme.Spacing.lg) / 3)
            HStack(spacing: Theme.Spacing.lg) {
                PomodoroPanel(timer: timer)
                    .frame(width: columnWidth)
                TodoPanel(store: todos, focusedID: activeList == .todo ? focusedTodo : nil)
                    .frame(width: columnWidth)
                ClipboardPanel(history: clipboard, shortcut: clipboardShortcut, focusedID: activeList == .clipboard ? focusedClip : nil)
                    .frame(width: columnWidth)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NotchCommands.page)) { note in
            guard let command = note.object as? PageCommand else { return }
            perform(command)
        }
    }

    private func perform(_ command: PageCommand) {
        switch command {
        case .moveLeft: activeList = .todo
        case .moveRight: activeList = .clipboard
        case .moveUp, .moveDown:
            if activeList == .todo {
                let ids = todos.items.map(\.id)
                focusedTodo = GridFocus.move(ids.firstIndex { $0 == focusedTodo }, count: ids.count, columns: 1, command: command).map { ids[$0] }
            } else {
                let ids = clipboard.visibleItems.map(\.id)
                focusedClip = GridFocus.move(ids.firstIndex { $0 == focusedClip }, count: ids.count, columns: 1, command: command).map { ids[$0] }
            }
        case .activate:
            if activeList == .todo, let id = focusedTodo {
                todos.toggle(id)
            } else if activeList == .clipboard, let item = clipboard.visibleItems.first(where: { $0.id == focusedClip }) {
                clipboard.copy(item)
            }
        case .alternate:
            if activeList == .clipboard, let item = clipboard.visibleItems.first(where: { $0.id == focusedClip }) { clipboard.paste(item) }
        case .delete:
            if activeList == .todo, let id = focusedTodo {
                todos.remove(id)
                focusedTodo = nil
            } else if activeList == .clipboard, let id = focusedClip {
                clipboard.remove(id)
                focusedClip = nil
            }
        case .pin:
            if activeList == .clipboard, let id = focusedClip { clipboard.togglePin(id) }
        default:
            break
        }
    }
}
