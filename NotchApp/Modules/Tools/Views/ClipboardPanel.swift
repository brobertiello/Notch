import AppKit
import SwiftUI

/// Tools page Clipboard column (SPEC §2.2): recent items, newest first. Click copies (the row
/// flashes "Copied"), ⌥-click pastes into the front app.
struct ClipboardPanel: View {
    let history: ClipboardHistory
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
                if history.items.isEmpty {
                    Text(history.isPaused ? "History is paused" : "Copy something — it shows up here")
                        .font(Theme.Fonts.small)
                        .foregroundStyle(Theme.Colors.textTertiary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: Theme.Spacing.sm) {
                            ForEach(history.items) { item in
                                ClipboardRow(item: item, history: history, isFocused: item.id == focusedID)
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
                Text(showsHints ? "↑↓ select · ⏎ copy · ⌥⏎ paste · ⌫ remove" : "Click to copy · ⌥-click to paste")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Clipboard history")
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
            if !history.items.isEmpty {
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
                .help("Remove every item from the clipboard history")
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
            if NSEvent.modifierFlags.contains(.option) {
                history.paste(item)
            } else {
                history.copy(item)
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
                Text(isCopied ? "Copied" : tag)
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
        .accessibilityLabel("\(kindName), \(preview)")
        .accessibilityValue(isCopied ? "Copied" : (item.sourceApp.map { "from \($0)" } ?? ""))
        .accessibilityHint("Copies it. Option-click pastes into the front app.")
        .accessibilityAction(named: "Paste") { history.paste(item) }
        .accessibilityAction(named: "Delete") { history.remove(item.id) }
        .contextMenu {
            Button("Copy") { history.copy(item) }
            Button("Paste") { history.paste(item) }
            Divider()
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
