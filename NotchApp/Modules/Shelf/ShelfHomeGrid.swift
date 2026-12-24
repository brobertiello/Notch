import Foundation

/// What the Home Shelf card's 4 × 2 grid holds. Pure — tested.
enum ShelfHomeGrid {
    static let columns = 4
    static let capacity = 8

    enum Cell: Equatable, Identifiable {
        case item(ShelfItem)
        /// The files that don't fit, as a count.
        case more(Int)
        /// A free place, by position.
        case empty(Int)

        var id: String {
            switch self {
            case .item(let item): item.id.uuidString
            case .more: "more"
            case .empty(let index): "empty-\(index)"
            }
        }
    }

    /// Newest first. Past eight, the last place counts the files that don't fit.
    static func cells(for items: [ShelfItem]) -> [Cell] {
        if items.count > capacity {
            return items.prefix(capacity - 1).map(Cell.item) + [.more(items.count - (capacity - 1))]
        }
        return items.map(Cell.item) + (items.count..<capacity).map(Cell.empty)
    }
}
