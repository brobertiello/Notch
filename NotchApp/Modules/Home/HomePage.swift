import SwiftUI

/// Home: cards from enabled modules, three per row, each as wide as its module's
/// `homeCardWeight` (Now playing is 1.35× — SPEC §2.2). Disabled modules' cards disappear and
/// the rows reflow; a short last row keeps the column widths. The full M5 layout (Today card,
/// spans) builds on this.
struct HomePage: View {
    let registry: ModuleRegistry

    private static let columns = 3

    private struct Entry: Identifiable {
        let id: ModuleID
        let weight: CGFloat
        let card: AnyView
    }

    var body: some View {
        let entries = registry.enabledModules.compactMap { module in
            module.homeCard().map { Entry(id: module.id, weight: module.homeCardWeight, card: $0) }
        }
        let rows = stride(from: 0, to: entries.count, by: Self.columns).map {
            Array(entries[$0..<min($0 + Self.columns, entries.count)])
        }
        VStack(spacing: Theme.Spacing.lg) {
            ForEach(rows.indices, id: \.self) { index in
                HomeRow(entries: rows[index])
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private struct HomeRow: View {
        let entries: [Entry]

        var body: some View {
            GeometryReader { proxy in
                let gaps = Theme.Spacing.lg * CGFloat(HomePage.columns - 1)
                // Empty slots count as one column each so a short row keeps the grid.
                let total = entries.reduce(0) { $0 + $1.weight } + CGFloat(HomePage.columns - entries.count)
                let unit = max(0, proxy.size.width - gaps) / total
                HStack(spacing: Theme.Spacing.lg) {
                    ForEach(entries) { entry in
                        entry.card.frame(width: unit * entry.weight)
                    }
                }
            }
            .frame(height: Theme.Size.homeRowHeight)
        }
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
