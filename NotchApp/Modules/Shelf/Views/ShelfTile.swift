import SwiftUI

/// One file on the Shelf page grid: preview, name, size, and a × remove button that overlaps
/// the top-right corner. Drag it out to use the file; double-click opens it; right-click for
/// pin, copy path, convert, resize, compress and zip.
struct ShelfTile: View {
    let item: ShelfItem
    let store: ShelfStore

    var body: some View {
        VStack(spacing: 0) {
            ShelfPreview(item: item, store: store, cornerRadius: Theme.Radius.innerCard)
                .frame(height: Theme.Size.shelfTileHeight)
                .overlay {
                    if store.busy.contains(item.id) {
                        RoundedRectangle(cornerRadius: Theme.Radius.innerCard, style: .continuous)
                            .fill(Theme.Colors.notch.opacity(0.6))
                            .overlay(ProgressView().controlSize(.small))
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(Theme.Fonts.ui(Theme.FontSize.micro, weight: .bold))
                            .foregroundStyle(Theme.Colors.accent)
                            .padding(Theme.Spacing.sm)
                            .accessibilityLabel("Pinned")
                    }
                }
                .padding(.bottom, Theme.Spacing.sm)
            Text(item.fileName)
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.chipText)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(item.formattedSize)
                .font(Theme.Fonts.ui(Theme.FontSize.micro))
                .foregroundStyle(Theme.Colors.textTertiary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { ShelfFileActions.open(item, store: store) }
        .onDrag { ShelfFileActions.dragProvider(for: item, store: store) }
        .help(item.fileName)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.fileName)
        .accessibilityValue(item.formattedSize)
        .accessibilityHint("Drag out to use the file")
        .accessibilityAction(named: "Open") { ShelfFileActions.open(item, store: store) }
        .accessibilityAction(named: item.isPinned ? "Unpin" : "Pin") { store.togglePin(item.id) }
        .overlay(alignment: .topTrailing) { removeButton }
        .contextMenu { ShelfItemMenu(item: item, store: store) }
    }

    private var removeButton: some View {
        // The visible disc is 22 pt; the hit area grows to the minimum touch target around it.
        let outset = Theme.Size.shelfRemoveOffset + (Theme.Size.minTouchTarget - Theme.Size.shelfRemoveButton) / 2
        return Button { store.remove(item.id) } label: {
            Image(systemName: "xmark")
                .font(Theme.Fonts.ui(Theme.FontSize.micro, weight: .bold))
                .foregroundStyle(Theme.Colors.textPrimary)
                .frame(width: Theme.Size.shelfRemoveButton, height: Theme.Size.shelfRemoveButton)
                .background(Circle().fill(Theme.Colors.dashedBorder))
                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                .contentShape(Circle())
        }
        .buttonStyle(ShelfPressDimStyle())
        .offset(x: outset, y: -outset)
        .accessibilityLabel("Remove \(item.fileName)")
    }
}

private struct ShelfPressDimStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// Right-click actions for a Shelf item. Converting, resizing, compressing and zipping add a
/// new item next to the original.
private struct ShelfItemMenu: View {
    let item: ShelfItem
    let store: ShelfStore

    var body: some View {
        Button("Open") { ShelfFileActions.open(item, store: store) }
        Button(item.isPinned ? "Unpin" : "Pin (Never Expires)") { store.togglePin(item.id) }
        Button("Copy Path") { store.copyPath(item) }
        if item.isImage, !item.isDirectory {
            Divider()
            Menu("Convert To") {
                ForEach(ShelfImageFormat.allCases.filter { $0 != ShelfImageFormat(fileName: item.fileName) }, id: \.self) { format in
                    Button(format.label) { store.convert(item, to: format) }
                }
            }
            Menu("Resize") {
                ForEach(ShelfResize.choices, id: \.self) { resize in
                    Button(resize.label) { store.resize(item, resize) }
                }
            }
        }
        if item.isMovie {
            Divider()
            ForEach(ShelfVideoPreset.allCases, id: \.self) { preset in
                Button(preset.label) { store.compressVideo(item, preset) }
            }
        }
        Divider()
        Button("Compress to ZIP") { store.zip([item]) }
        Divider()
        Button("Remove", role: .destructive) { store.remove(item.id) }
    }
}
