import AppKit
import SwiftUI

/// Tools page Clipboard column (SPEC §2.2): a search field, pinned snippets, then recent items,
/// newest first. Click copies (the row flashes "Copied"), ⌥-click pastes into the front app,
/// ⇧ with either drops the formatting.
struct ClipboardPanel: View {
    @Bindable var history: ClipboardHistory
    /// Global shortcut label for this page ("Fn V").
    let shortcut: String
    /// The row the arrow keys are on (the list is active).
    var focusedID: UUID?
    @AppStorage("showsKeyboardHints") private var showsHints = false
    /// "Clear" asks once more ("Clear all?") before wiping the history.
    @State private var confirmingClear = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                header
                if !history.items.isEmpty { searchField }
                let visible = history.visibleItems
                if visible.isEmpty {
                    if !history.items.isEmpty {
                        PlaceholderContent(icon: "magnifyingglass", title: "No matches", detail: "Nothing matches “\(history.query)”")
                    } else if history.isPaused {
                        PlaceholderContent(icon: "pause.circle", title: "History is paused", detail: "Resume to keep what you copy")
                    } else {
                        PlaceholderContent(icon: "doc.on.clipboard", title: "Nothing copied yet", detail: "Copy something — it shows up here")
                    }
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                            let hasPinned = visible.first?.isPinned == true
                            ForEach(Array(visible.enumerated()), id: \.element.id) { index, item in
                                if hasPinned, index == 0 { sectionTitle("PINNED") }
                                if hasPinned, !item.isPinned, index > 0, visible[index - 1].isPinned { sectionTitle("RECENT") }
                                ClipboardRow(item: item, history: history, isFocused: item.id == focusedID)
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
                // How to use the rows; nothing to explain while there are none.
                if !visible.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        ForEach(showsHints ? ["↑↓ select · ⏎ copy · ⌥⏎ paste · P pin · ⌫ remove", "↑↓ · ⏎ copy · ⌥⏎ paste · P pin"]
                                           : ["Click to copy · ⌥-click to paste · ⇧ plain text", "Click copies · ⌥ pastes · ⇧ plain text"],
                                id: \.self) { hint in
                            Text(hint).fixedSize()
                        }
                    }
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Clipboard history")
    }

    private var searchField: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Image(systemName: "magnifyingglass")
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.textTertiary)
                .accessibilityHidden(true)
            TextField("Search clipboard", text: $history.query,
                      prompt: Text("Search").foregroundStyle(Theme.Colors.textTertiary))
                .textFieldStyle(.plain)
                .font(Theme.Fonts.small)
                .foregroundStyle(Theme.Colors.textPrimary)
                .accessibilityLabel("Search clipboard history")
            if !history.query.isEmpty {
                Button { history.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(ToolsPlainButtonStyle())
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
        .frame(height: Theme.Size.todoInputHeight)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(Theme.Colors.input))
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(Theme.Fonts.ui(Theme.FontSize.micro, weight: .semibold))
            .tracking(Theme.Size.agentsCaptionTracking)
            .foregroundStyle(Theme.Colors.textTertiary)
            .padding(.horizontal, Theme.Spacing.xs)
            .accessibilityAddTraits(.isHeader)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
            Text("Clipboard")
                .font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Theme.Spacing.sm)
            if !shortcut.isEmpty {
                Text(shortcut)
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .accessibilityLabel("Shortcut \(shortcut)")
            }
            if history.items.contains(where: { !$0.isPinned }) {
                Button(confirmingClear ? "Clear all?" : "Clear") {
                    if confirmingClear {
                        history.clear()
                        confirmingClear = false
                    } else {
                        confirmingClear = true
                    }
                }
                .buttonStyle(ToolsPlainButtonStyle())
                .font(Theme.Fonts.caption.weight(confirmingClear ? .semibold : .regular))
                .foregroundStyle(confirmingClear ? Theme.Colors.statusNeedsYou : Theme.Colors.textSecondary)
                .help("Remove every item from the clipboard history except pinned ones")
                .accessibilityLabel(confirmingClear ? "Confirm clearing clipboard history" : "Clear clipboard history")
                .task(id: confirmingClear) {
                    // The second click has to come soon; otherwise it's back to plain "Clear".
                    guard confirmingClear else { return }
                    try? await Task.sleep(for: .seconds(Theme.Motion.confirmWindow))
                    confirmingClear = false
                }
            }
            Button(history.isPaused ? "Resume" : "Pause") { history.isPaused.toggle() }
                .buttonStyle(ToolsPlainButtonStyle())
                .font(Theme.Fonts.caption)
                .foregroundStyle(history.isPaused ? Theme.Colors.accent : Theme.Colors.textSecondary)
                .help(history.isPaused ? "Resume recording copies" : "Stop recording copies")
                .accessibilityLabel(history.isPaused ? "Resume clipboard history" : "Pause clipboard history")
        }
        .lineLimit(1)
    }
}

/// One history entry: preview line + source-app tag ("Copied" in green right after copying).
private struct ClipboardRow: View {
    let item: ClipboardItem
    let history: ClipboardHistory
    var isFocused = false

    /// Characters of the item considered for the one-line preview.
    private static let previewLimit = 300

    var body: some View {
        let isCopied = history.copiedItemID == item.id
        Button {
            let flags = NSEvent.modifierFlags
            let plain = flags.contains(.shift)
            if flags.contains(.option) {
                history.paste(item, plain: plain)
            } else {
                history.copy(item, plain: plain)
            }
        } label: {
            HStack(spacing: Theme.Size.clipboardItemGap) {
                leadingIcon
                Text(preview)
                    .font(item.kind == .code ? Theme.Fonts.mono(Theme.FontSize.small) : Theme.Fonts.small)
                    .foregroundStyle(Theme.Colors.clipboardText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if item.isPinned, !isCopied {
                    Image(systemName: "pin.fill")
                        .font(Theme.Fonts.ui(Theme.FontSize.micro))
                        .foregroundStyle(Theme.Colors.accent)
                        .accessibilityHidden(true)
                }
                Text(isCopied ? (history.copiedPlain ? "Plain Copied" : "Copied") : tag)
                    .font(Theme.Fonts.ui(Theme.FontSize.micro))
                    .foregroundStyle(isCopied ? Theme.Colors.statusDone : Theme.Colors.textTertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.vertical, Theme.Size.clipboardRowPaddingV)
            .padding(.horizontal, Theme.Spacing.md)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .fill(isCopied ? Theme.Colors.clipboardCopiedBg : Theme.Colors.surfaceRaised))
            .overlay { if isFocused { RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).strokeBorder(Theme.Colors.accent, lineWidth: 2) } }
        }
        .buttonStyle(ToolsPlainButtonStyle())
        .help(String(item.text.prefix(Self.previewLimit)))
        .accessibilityLabel("\(item.isPinned ? "Pinned " : "")\(kindName), \(preview)")
        .accessibilityValue(isCopied ? (history.copiedPlain ? "Copied as plain text" : "Copied") : (item.sourceApp.map { "from \($0)" } ?? ""))
        .accessibilityHint("Copies it. Option-click pastes into the front app.")
        .accessibilityAction(named: "Paste") { history.paste(item) }
        .accessibilityAction(named: item.isPinned ? "Unpin" : "Pin") { history.togglePin(item.id) }
        .accessibilityAction(named: "Delete") { history.remove(item.id) }
        .contextMenu {
            Button("Copy") { history.copy(item) }
            Button("Paste") { history.paste(item) }
            if item.richText != nil {
                Button("Copy as Plain Text") { history.copy(item, plain: true) }
                Button("Paste as Plain Text") { history.paste(item, plain: true) }
            }
            Divider()
            Button(item.isPinned ? "Unpin" : "Pin") { history.togglePin(item.id) }
            Button("Delete") { history.remove(item.id) }
        }
    }

    @ViewBuilder private var leadingIcon: some View {
        switch item.kind {
        case .image:
            if let image = history.image(for: item) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: Theme.Size.clipboardThumbnail, height: Theme.Size.clipboardThumbnail)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Size.clipboardThumbnailRadius, style: .continuous))
                    .accessibilityHidden(true)
            } else {
                symbol("photo")
            }
        case .file:
            symbol("doc")
        case .text, .code, .link:
            EmptyView()
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(Theme.Fonts.small)
            .foregroundStyle(Theme.Colors.textTertiary)
            .frame(width: Theme.Size.clipboardThumbnail, height: Theme.Size.clipboardThumbnail)
            .accessibilityHidden(true)
    }

    /// One line: whitespace runs collapsed; files show their names.
    private var preview: String {
        switch item.kind {
        case .file:
            return item.text
                .split(whereSeparator: \.isNewline)
                .map { URL(fileURLWithPath: String($0)).lastPathComponent }
                .joined(separator: ", ")
        default:
            return item.text.prefix(Self.previewLimit)
                .split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
        }
    }

    private var tag: String { item.sourceApp ?? kindName }

    private var kindName: String {
        switch item.kind {
        case .text: "Text"
        case .code: "Code"
        case .link: "Link"
        case .file: "File"
        case .image: "Image"
        }
    }
}
