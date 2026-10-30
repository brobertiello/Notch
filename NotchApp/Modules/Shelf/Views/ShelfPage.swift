import SwiftUI

/// Shelf tab (SPEC §2.2): dashed drop area with a 6-column grid of file tiles, then
/// AirDrop all / Clear shelf and the store's status line.
struct ShelfPage: View {
    let store: ShelfStore
    /// The tile the arrow keys are on.
    @State private var focusedID: UUID?
    @AppStorage("showsKeyboardHints") private var showsHints = false

    private static let columns = Array(
        repeating: GridItem(.flexible(minimum: 0), spacing: Theme.Size.shelfGridGap, alignment: .top),
        count: 6
    )

    var body: some View {
        VStack(spacing: Theme.Spacing.lg) {
            section
            actions
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { store.pruneMissingFiles() }
        .onReceive(NotificationCenter.default.publisher(for: NotchCommands.page)) { note in
            guard let command = note.object as? PageCommand else { return }
            perform(command)
        }
    }

    /// ← → ↑ ↓ move, Return opens, Space previews, Delete removes, P pins.
    private func perform(_ command: PageCommand) {
        let items = store.items
        let index = items.firstIndex { $0.id == focusedID }
        switch command {
        case .moveLeft, .moveRight, .moveUp, .moveDown:
            if let next = GridFocus.move(index, count: items.count, columns: Self.columns.count, command: command) {
                focusedID = items[next].id
            }
        case .activate:
            if let index { ShelfFileActions.open(items[index], store: store) }
        case .preview:
            if let index { ShelfFileActions.toggleQuickLook(items[index], store: store) }
        case .delete:
            guard let index else { return }
            focusedID = items.indices.contains(index + 1) ? items[index + 1].id : (index > 0 ? items[index - 1].id : nil)
            store.remove(items[index].id)
        case .pin:
            if let index { store.togglePin(items[index].id) }
        default:
            break
        }
    }

    private var section: some View {
        VStack(spacing: 0) {
            header
            if store.items.isEmpty {
                Text("Shelf is empty — drag files onto the notch")
                    .font(Theme.Fonts.body)
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                grid
            }
        }
        .padding(Theme.Size.shelfSectionPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(ShelfDashedBorder())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Shelf items")
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
            Text("Shelf")
                .font(Theme.Fonts.ui(Theme.FontSize.section, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text("\(ShelfText.count(store.items.count)) · items expire after \(ShelfText.lifetime(store.lifetime))")
                .font(Theme.Fonts.small)
                .foregroundStyle(Theme.Colors.textTertiary)
            Spacer(minLength: Theme.Spacing.md)
            Text(showsHints ? "← → move · Space Quick Look · ⏎ open · P pin · ⌫ remove" : "Drop files here · drag out to use · right-click for more")
                .font(Theme.Fonts.small)
                .foregroundStyle(Theme.Colors.textTertiary)
        }
        .lineLimit(1)
    }

    /// The × buttons stick out of the tiles, so the scrolled content gets that much breathing
    /// room inside the scroll view, which grows outward by the same amount to keep alignment.
    private var grid: some View {
        let overhang = Theme.Size.shelfRemoveOffset
        return ScrollView(.vertical, showsIndicators: false) {
            LazyVGrid(columns: Self.columns, spacing: Theme.Size.shelfGridGap) {
                ForEach(store.items) { item in
                    ShelfTile(item: item, store: store, isFocused: item.id == focusedID)
                }
            }
            .padding(overhang)
        }
        .padding(.horizontal, -overhang)
        .padding(.bottom, -overhang)
        .padding(.top, Theme.Spacing.xl - overhang)
    }

    private var actions: some View {
        HStack(spacing: Theme.Spacing.md) {
            Button { store.airDropAll() } label: { ShelfAirDropLabel() }
                .buttonStyle(ShelfButtonStyle())
            Button("Zip all") { store.zip(store.items) }
                .buttonStyle(ShelfButtonStyle(background: Theme.Colors.surface, foreground: Theme.Colors.textSecondary))
                .disabled(store.items.count < 2)
                .help("Compress every item into one ZIP on the Shelf")
            Button("Clear shelf") { store.clear() }
                .buttonStyle(ShelfButtonStyle(background: Theme.Colors.surface, foreground: Theme.Colors.textSecondary))
            if let message = store.message {
                Text(message)
                    .font(Theme.Fonts.small)
                    .foregroundStyle(Theme.Colors.airdropBorder)
                    .lineLimit(1)
                    .padding(.leading, Theme.Spacing.sm)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Spacer(minLength: 0)
        }
        .disabled(store.items.isEmpty)
    }
}
