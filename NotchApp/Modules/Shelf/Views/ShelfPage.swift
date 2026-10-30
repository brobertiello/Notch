import SwiftUI

/// Shelf tab (SPEC §2.2): dashed drop area with a 6-column grid of file tiles, then
/// AirDrop all / Clear shelf and the store's status line.
struct ShelfPage: View {
    let store: ShelfStore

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
            Text("Drop files here · drag out to use · right-click for more")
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
                    ShelfTile(item: item, store: store)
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
