import SwiftUI

/// One file on the Shelf page grid: preview, name, size, and a × remove button that overlaps
/// the top-right corner. Drag it out to use the file; double-click opens it.
struct ShelfTile: View {
    let item: ShelfItem
    let store: ShelfStore

    var body: some View {
        VStack(spacing: 0) {
            ShelfPreview(item: item, store: store, cornerRadius: Theme.Radius.innerCard)
                .frame(height: Theme.Size.shelfTileHeight)
                .padding(.bottom, Theme.Spacing.sm)
            Text(item.fileName)
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.chipText)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(item.formattedSize)
                .font(Theme.Fonts.ui(Theme.FontSize.micro))
                .foregroundStyle(Theme.Colors.textQuaternary)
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
        .overlay(alignment: .topTrailing) { removeButton }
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
