import SwiftUI

/// Home: cards from enabled modules in a 3-column grid; disabled modules' cards disappear
/// and the grid reflows. The exact SPEC §2.2 layout (1.35fr first column, spans) lands in M5.
struct HomePage: View {
    let registry: ModuleRegistry

    private let columns = Array(repeating: GridItem(.flexible(), spacing: Theme.Spacing.lg), count: 3)

    var body: some View {
        let cards = registry.enabledModules.compactMap { module in module.homeCard().map { (module.id, $0) } }
        LazyVGrid(columns: columns, spacing: Theme.Spacing.lg) {
            ForEach(cards, id: \.0) { _, card in
                card.frame(height: Theme.Size.homeRowHeight)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Shared card chrome used by Home cards and pages.
struct Card<Content: View>: View {
    var padding: CGFloat = Theme.Spacing.xl
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.Colors.surface))
    }
}

/// Stand-in for pages and cards whose milestone hasn't landed yet.
struct PlaceholderContent: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: icon)
                .font(Theme.Fonts.ui(Theme.FontSize.headline))
                .foregroundStyle(Theme.Colors.textTertiary)
                .accessibilityHidden(true)
            Text(title).font(Theme.Fonts.ui(Theme.FontSize.title, weight: .semibold))
            Text(detail).font(Theme.Fonts.small).foregroundStyle(Theme.Colors.textTertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
