import SwiftUI

/// Home (SPEC §2.2): every enabled module's Home card on a 3-column grid (1.35fr · 1fr · 1fr,
/// rows that fill the page) in `HomeGrid.order`, placed like CSS grid auto-flow so disabled modules' cards
/// disappear and the rest reflow.
struct HomePage: View {
    let registry: ModuleRegistry

    private struct Entry: Identifiable {
        let id: ModuleID
        let span: Int
        let card: AnyView
    }

    private static let columnWeights: [CGFloat] = [Theme.Size.homeWideCardWeight, 1, 1]

    var body: some View {
        let entries = orderedModules.compactMap { module in
            module.homeCard().map { Entry(id: module.id, span: module.homeCardSpan, card: $0) }
        }
        let placements = HomeGrid.place(spans: entries.map(\.span), columns: Self.columnWeights.count)
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                ForEach(Array(zip(entries, placements)), id: \.0.id) { entry, placement in
                    let frame = HomeGrid.frame(for: placement, weights: Self.columnWeights, width: proxy.size.width,
                                               rowHeight: Theme.Size.homeRowHeight, gap: Theme.Spacing.lg)
                    entry.card
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var orderedModules: [any NotchModule] {
        let enabled = registry.enabledModules.filter { registry.showsHomeCard($0.id) }
        let ranked = HomeGrid.order.compactMap { id in enabled.first { $0.id == id } }
        return ranked + enabled.filter { !HomeGrid.order.contains($0.id) }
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

/// The empty state every page and card shows: a symbol, what is missing, and how to fill it.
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
        .multilineTextAlignment(.center)
        .lineLimit(2)
        .padding(.horizontal, Theme.Spacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
