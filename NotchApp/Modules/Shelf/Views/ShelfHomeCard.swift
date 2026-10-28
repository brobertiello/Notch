import SwiftUI

/// Home row-2 Shelf card: count, the three newest files, and "AirDrop all".
struct ShelfHomeCard: View {
    let store: ShelfStore

    private static let previewCount = 3

    var body: some View {
        Group {
            if store.items.isEmpty {
                PlaceholderContent(icon: "tray", title: "Shelf is empty", detail: "Drag files onto the notch")
            } else {
                content
            }
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(ShelfDashedBorder())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Shelf")
        .onAppear { store.pruneMissingFiles() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Theme.Size.shelfPreviewGap) {
            HStack(alignment: .firstTextBaseline) {
                Text("Shelf")
                    .font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
                Spacer(minLength: Theme.Spacing.sm)
                Text(ShelfText.count(store.items.count))
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
            }
            HStack(alignment: .top, spacing: Theme.Size.shelfPreviewGap) {
                ForEach(store.items.prefix(Self.previewCount)) { item in
                    preview(item)
                }
            }
            Spacer(minLength: 0)
            Button { store.airDropAll() } label: { Text("AirDrop all") }
                .buttonStyle(ShelfButtonStyle(font: Theme.Fonts.small,
                                              paddingV: Theme.Size.shelfHomeButtonPadding,
                                              paddingH: Theme.Size.shelfHomeButtonPadding,
                                              fillsWidth: true))
        }
    }

    private func preview(_ item: ShelfItem) -> some View {
        VStack(spacing: Theme.Spacing.xs) {
            ShelfPreview(item: item, store: store, cornerRadius: Theme.Radius.control, badgeSize: Theme.FontSize.micro)
                .frame(width: Theme.Size.shelfHomePreview, height: Theme.Size.shelfHomePreview)
            Text(item.fileName)
                .font(Theme.Fonts.ui(Theme.FontSize.micro))
                .foregroundStyle(Theme.Colors.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(width: Theme.Size.shelfHomePreview)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { ShelfFileActions.open(item, store: store) }
        .onDrag { ShelfFileActions.dragProvider(for: item, store: store) }
        .help(item.fileName)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.fileName)
        .accessibilityValue(item.formattedSize)
        .accessibilityAction(named: "Open") { ShelfFileActions.open(item, store: store) }
    }
}
