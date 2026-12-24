import Foundation

/// How the Home "Claude agents" card divides its height. Pure — tested.
enum AgentsHomeLayout {
    /// The most lines of the first session's latest activity shown in the room the rows leave
    /// (the card shows as many of these as fit).
    static let maxTailLines = 5

    /// Session rows under the header, or under a request, question or "while you were away" row.
    /// Five fit the card's row height (`Theme.Size.homeRowHeight`); a top row takes the room of two.
    static func rows(sessions: Int, hasTopRow: Bool) -> Int {
        min(sessions, hasTopRow ? 3 : 5)
    }
}
