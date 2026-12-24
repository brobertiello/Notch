import SwiftUI

/// Home row-2 Shelf card: count, a 4 × 2 grid of the newest files (`ShelfHomeGrid`), the name of
/// the file under the pointer (else the newest), "AirDrop all" and a way into the Shelf tab.
struct ShelfHomeCard: View {
    let store: ShelfStore
    /// The file whose name the caption shows.
    @State private var hoveredID: UUID?

    var body: some View {
        Group {
            if store.items.isEmpty {
                PlaceholderContent(icon: "tray", title: "Shelf is empty", detail: "Drag files onto the notch")
            } else {
                content
            }
        }
        .padding(Theme.Spacing.lg)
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
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Size.shelfPreviewGap), count: ShelfHomeGrid.columns),
                      spacing: Theme.Size.shelfPreviewGap) {
                ForEach(ShelfHomeGrid.cells(for: store.items)) { cell in
                    switch cell {
                    case .item(let item): preview(item)
                    case .more(let count): more(count)
                    case .empty:
                        RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                            .strokeBorder(Theme.Colors.dashedBorder, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .aspectRatio(1, contentMode: .fit)
                            .accessibilityHidden(true)
                    }
                }
            }
            caption
            HStack(spacing: Theme.Spacing.sm) {
                Button { store.airDropAll() } label: { ShelfAirDropLabel() }
                    .buttonStyle(ShelfButtonStyle(font: Theme.Fonts.small,
                                                  paddingV: Theme.Size.shelfHomeButtonPadding,
                                                  paddingH: Theme.Size.shelfHomeButtonPadding,
                                                  fillsWidth: true))
                Button("Open") { NotchCommands.open(.shelf) }
                    .buttonStyle(ShelfButtonStyle(foreground: Theme.Colors.textSecondary, font: Theme.Fonts.small,
                                                  paddingV: Theme.Size.shelfHomeButtonPadding, paddingH: Theme.Spacing.lg))
                    .fixedSize()
                    .accessibilityLabel("Open the Shelf tab")
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    /// "Meeting notes.txt · 2 KB": the file under the pointer, else the newest.
    @ViewBuilder private var caption: some View {
        if let item = store.items.first(where: { $0.id == hoveredID }) ?? store.items.first {
            HStack(spacing: Theme.Spacing.xs) {
                Text(item.fileName)
                    .truncationMode(.middle)
                Text("· " + item.formattedSize)
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .fixedSize()
            }
            .font(Theme.Fonts.ui(Theme.FontSize.micro))
            .foregroundStyle(Theme.Colors.textSecondary)
            .lineLimit(1)
            .accessibilityHidden(true) // each file says its own name and size
        }
    }

    private func preview(_ item: ShelfItem) -> some View {
        ShelfPreview(item: item, store: store, cornerRadius: Theme.Radius.control, badgeSize: Theme.FontSize.micro)
            .aspectRatio(1, contentMode: .fit)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { hoveredID = item.id } else if hoveredID == item.id { hoveredID = nil }
            }
            .onTapGesture(count: 2) { ShelfFileActions.open(item, store: store) }
            .onDrag { ShelfFileActions.dragProvider(for: item, store: store) }
            .help(item.fileName)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.fileName)
            .accessibilityValue(item.formattedSize)
            .accessibilityAction(named: "Open") { ShelfFileActions.open(item, store: store) }
    }

    /// "+4": the files that don't fit; opens the Shelf tab.
    private func more(_ count: Int) -> some View {
        Button { NotchCommands.open(.shelf) } label: {
            Text("+\(count)")
                .font(Theme.Fonts.mono(Theme.FontSize.caption))
                .foregroundStyle(Theme.Colors.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .aspectRatio(1, contentMode: .fit)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(Theme.Colors.chip))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(count) more on the Shelf tab")
    }
}
