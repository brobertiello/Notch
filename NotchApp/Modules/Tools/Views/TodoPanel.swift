import SwiftUI

/// Tools page To-do column (SPEC §2.2): done count, scrolling checklist, "Add a task" field.
struct TodoPanel: View {
    let store: TodoStore
    /// The row the arrow keys are on (the list is active).
    var focusedID: UUID?

    @State private var draft = ""

    var body: some View {
        Card {
            ScrollViewReader { proxy in
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    header
                    if store.items.isEmpty {
                        PlaceholderContent(icon: "checklist", title: "No tasks yet", detail: "Add one below")
                    } else {
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVStack(alignment: .leading, spacing: Theme.Size.todoRowGap) {
                                ForEach(store.items) { item in
                                    TodoRow(item: item, store: store, isFocused: item.id == focusedID).id(item.id)
                                }
                            }
                        }
                        .frame(maxHeight: .infinity)
                    }
                    addField { id in proxy.scrollTo(id, anchor: .bottom) }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("To-do")
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("To-do")
                .font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            if case .connected(let list) = store.reminders.status {
                Label(list, systemImage: "checklist")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .help("Synced with the “\(list)” list in Reminders")
                    .accessibilityLabel("Synced with Reminders list \(list)")
            }
            Spacer(minLength: Theme.Spacing.sm)
            if !store.items.isEmpty { // "0 of 0 done" says nothing
                Text("\(store.doneCount) of \(store.items.count) done")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
            }
        }
        .lineLimit(1)
    }

    private var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func addField(scrollTo: @escaping (UUID) -> Void) -> some View {
        let submit = {
            guard let item = store.add(trimmedDraft) else { return }
            draft = ""
            scrollTo(item.id)
        }
        return HStack(spacing: Theme.Spacing.sm) {
            TextField("New task", text: $draft,
                      prompt: Text("Add a task").foregroundStyle(Theme.Colors.textTertiary))
                .textFieldStyle(.plain)
                .font(Theme.Fonts.small)
                .foregroundStyle(Theme.Colors.textPrimary)
                .padding(.horizontal, Theme.Spacing.md)
                .frame(height: Theme.Size.todoInputHeight)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                    .fill(Theme.Colors.input))
                .onSubmit(submit)
                .accessibilityLabel("New task")
            Button("Add", action: submit)
                .buttonStyle(ToolsControlButtonStyle())
                .disabled(trimmedDraft.isEmpty)
                .accessibilityLabel("Add task")
        }
    }
}

/// One checklist row: click toggles; hover shows ×, secondary-click offers Delete.
private struct TodoRow: View {
    let item: TodoItem
    let store: TodoStore
    var isFocused = false

    @State private var isHovering = false

    var body: some View {
        Button { store.toggle(item.id) } label: {
            HStack(spacing: Theme.Spacing.md) {
                TodoCheckbox(isDone: item.done)
                Text(item.text)
                    .font(Theme.Fonts.body)
                    .foregroundStyle(item.done ? Theme.Colors.textTertiary : Theme.Colors.textPrimary)
                    .strikethrough(item.done, color: Theme.Colors.textTertiary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.vertical, Theme.Size.todoRowPaddingV)
            .padding(.horizontal, Theme.Spacing.xs)
        }
        .buttonStyle(ToolsPlainButtonStyle())
        .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
            .fill(isFocused ? Theme.Colors.surfaceRaised : .clear))
        .overlay { if isFocused { RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).strokeBorder(Theme.Colors.accent, lineWidth: 2) } }
        .accessibilityLabel(item.text)
        .accessibilityValue(item.done ? "Done" : "Not done")
        .accessibilityHint("Toggles the task")
        .accessibilityAddTraits(item.done ? .isSelected : [])
        .accessibilityAction(named: "Delete") { store.remove(item.id) }
        // The × sits over the row's trailing edge on hover, so the text keeps the full width.
        .overlay(alignment: .trailing) {
            Button { store.remove(item.id) } label: {
                Image(systemName: "xmark")
                    .font(Theme.Fonts.ui(Theme.FontSize.caption, weight: .semibold))
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
            }
            .buttonStyle(ToolsPlainButtonStyle())
            .padding(.leading, Theme.Spacing.lg)
            .background {
                let fill = isFocused ? Theme.Colors.surfaceRaised : Theme.Colors.surface
                LinearGradient(colors: [fill.opacity(0), fill], startPoint: .leading, endPoint: .center)
            }
            .help("Delete")
            .accessibilityLabel("Delete \(item.text)")
            // Hover-only affordance; VoiceOver uses the row's Delete action instead.
            .opacity(isHovering ? 1 : 0)
            .allowsHitTesting(isHovering)
            .accessibilityHidden(true)
        }
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Delete") { store.remove(item.id) }
        }
    }
}

/// 16 pt rounded checkbox: accent fill with a black check when done, outlined otherwise.
private struct TodoCheckbox: View {
    let isDone: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Size.todoCheckboxRadius, style: .continuous)
        ZStack {
            if isDone {
                shape.fill(Theme.Colors.accent)
                Image(systemName: "checkmark")
                    .font(Theme.Fonts.ui(Theme.Size.todoCheckGlyph, weight: .heavy))
                    .foregroundStyle(Theme.Colors.textOnAccent)
            } else {
                shape.strokeBorder(Theme.Colors.todoCheckboxBorder, lineWidth: Theme.Size.todoCheckboxBorder)
            }
        }
        .frame(width: Theme.Size.todoCheckbox, height: Theme.Size.todoCheckbox)
        .accessibilityHidden(true)
    }
}
