import CoreGraphics

/// Home page placement (SPEC §2.2): a 3-column grid (1.35fr · 1fr · 1fr) with fixed-height rows,
/// cards placed in order like CSS grid auto-flow — a card that doesn't fit in what's left of the
/// row starts the next one. Disabled modules' cards are simply absent, so the rest reflow.
/// Pure — unit-tested.
enum HomeGrid {
    struct Placement: Equatable, Sendable {
        let row: Int
        let column: Int
        let span: Int
    }

    /// Placements for cards with the given column spans (clamped to 1…columns).
    static func place(spans: [Int], columns: Int) -> [Placement] {
        var placements: [Placement] = []
        var row = 0, column = 0
        for requested in spans {
            let span = min(max(requested, 1), columns)
            if column + span > columns {
                row += 1
                column = 0
            }
            placements.append(Placement(row: row, column: column, span: span))
            column += span
            if column == columns {
                row += 1
                column = 0
            }
        }
        return placements
    }

    /// The card's frame inside a grid `width` wide, for columns sized by `weights` (fr units).
    static func frame(for placement: Placement, weights: [CGFloat], width: CGFloat, rowHeight: CGFloat, gap: CGFloat) -> CGRect {
        let columns = weights.count
        let unit = max(0, width - gap * CGFloat(columns - 1)) / weights.reduce(0, +)
        let x = weights.prefix(placement.column).reduce(0) { $0 + $1 * unit + gap }
        let spanned = weights[placement.column..<min(placement.column + placement.span, columns)]
        let w = spanned.reduce(0) { $0 + $1 * unit } + gap * CGFloat(spanned.count - 1)
        return CGRect(x: x, y: CGFloat(placement.row) * (rowHeight + gap), width: w, height: rowHeight)
    }

    /// SPEC §2.2 order: Now playing · Today · Pomodoro / Claude agents · Shelf; other modules
    /// with a Home card follow.
    static let order: [ModuleID] = [.media, .home, .tools, .agents, .shelf]
}
