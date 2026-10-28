import CoreGraphics
import Testing
@testable import Notch

/// Spec: SPEC §2.2 "Home" — 3-column grid (1.35fr · 1fr · 1fr), rows 200 pt, gap 12.
/// Row 1: Now playing · Today · Pomodoro; Row 2: Claude agents (span 2) · Shelf.
/// Disabled modules' cards disappear and the grid reflows like CSS grid auto-flow
/// (design/Prototype.dc.html: `grid-template-columns: 1.35fr 1fr 1fr; grid-auto-rows: 200px; gap: 12px`).
@Suite("HomeGrid")
struct HomeGridTests {
    typealias P = HomeGrid.Placement

    static let weights: [CGFloat] = [1.35, 1, 1]
    static let width: CGFloat = 800
    static let rowHeight: CGFloat = 200
    static let gap: CGFloat = 12
    static let tolerance: CGFloat = 0.0001

    /// Column span of each module's Home card, per SPEC §2.2 (only Claude agents spans 2).
    static func span(_ id: ModuleID) -> Int { id == .agents ? 2 : 1 }

    static func spans(without disabled: Set<ModuleID>) -> [Int] {
        HomeGrid.order.filter { !disabled.contains($0) }.map(span)
    }

    static func frame(_ placement: P) -> CGRect {
        HomeGrid.frame(for: placement, weights: weights, width: width, rowHeight: rowHeight, gap: gap)
    }

    static func close(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < tolerance }

    // MARK: - Order

    @Test("Order is Now playing · Today · Pomodoro · Claude agents · Shelf")
    func order() {
        #expect(HomeGrid.order == [.media, .home, .tools, .agents, .shelf])
    }

    // MARK: - Placement

    @Test("Full spec layout: row 0 cols 0,1,2; row 1 agents col 0 span 2, shelf col 2")
    func fullLayout() {
        #expect(Self.spans(without: []) == [1, 1, 1, 2, 1])
        #expect(HomeGrid.place(spans: [1, 1, 1, 2, 1], columns: 3) == [
            P(row: 0, column: 0, span: 1),
            P(row: 0, column: 1, span: 1),
            P(row: 0, column: 2, span: 1),
            P(row: 1, column: 0, span: 2),
            P(row: 1, column: 2, span: 1),
        ])
    }

    @Test("Media disabled: Today/Pomodoro fill row 0, Agents doesn't fit col 2 and wraps")
    func mediaDisabled() {
        let spans = Self.spans(without: [.media])
        #expect(spans == [1, 1, 2, 1])
        #expect(HomeGrid.place(spans: spans, columns: 3) == [
            P(row: 0, column: 0, span: 1), // Today
            P(row: 0, column: 1, span: 1), // Pomodoro
            P(row: 1, column: 0, span: 2), // Claude agents
            P(row: 1, column: 2, span: 1), // Shelf
        ])
    }

    @Test("Tools (Pomodoro) disabled: Agents wraps past the free col 2, Shelf beside it")
    func toolsDisabled() {
        let spans = Self.spans(without: [.tools])
        #expect(spans == [1, 1, 2, 1])
        #expect(HomeGrid.place(spans: spans, columns: 3) == [
            P(row: 0, column: 0, span: 1), // Now playing
            P(row: 0, column: 1, span: 1), // Today
            P(row: 1, column: 0, span: 2), // Claude agents
            P(row: 1, column: 2, span: 1), // Shelf
        ])
    }

    @Test("Agents disabled: Shelf starts row 1")
    func agentsDisabled() {
        let spans = Self.spans(without: [.agents])
        #expect(HomeGrid.place(spans: spans, columns: 3) == [
            P(row: 0, column: 0, span: 1),
            P(row: 0, column: 1, span: 1),
            P(row: 0, column: 2, span: 1),
            P(row: 1, column: 0, span: 1),
        ])
    }

    @Test("Shelf and Media disabled: Agents wraps to row 1 alone")
    func shelfAndMediaDisabled() {
        #expect(HomeGrid.place(spans: Self.spans(without: [.media, .shelf]), columns: 3) == [
            P(row: 0, column: 0, span: 1),
            P(row: 0, column: 1, span: 1),
            P(row: 1, column: 0, span: 2),
        ])
    }

    @Test("A span-2 card that would start at column 2 wraps to the next row")
    func spanTwoAtLastColumnWraps() {
        #expect(HomeGrid.place(spans: [1, 1, 2], columns: 3) == [
            P(row: 0, column: 0, span: 1),
            P(row: 0, column: 1, span: 1),
            P(row: 1, column: 0, span: 2),
        ])
    }

    @Test("A span-2 card at column 1 fits on the same row")
    func spanTwoAtColumnOneFits() {
        #expect(HomeGrid.place(spans: [1, 2, 1], columns: 3) == [
            P(row: 0, column: 0, span: 1),
            P(row: 0, column: 1, span: 2),
            P(row: 1, column: 0, span: 1),
        ])
    }

    @Test("Spans larger than the column count clamp to full width; spans < 1 clamp to 1")
    func spansClamp() {
        #expect(HomeGrid.place(spans: [5, 1, 0, -3], columns: 3) == [
            P(row: 0, column: 0, span: 3),
            P(row: 1, column: 0, span: 1),
            P(row: 1, column: 1, span: 1),
            P(row: 1, column: 2, span: 1),
        ])
    }

    @Test("A full-width card after a partial row starts a new row")
    func fullWidthAfterPartialRow() {
        #expect(HomeGrid.place(spans: [1, 3, 1], columns: 3) == [
            P(row: 0, column: 0, span: 1),
            P(row: 1, column: 0, span: 3),
            P(row: 2, column: 0, span: 1),
        ])
    }

    @Test("No cards → no placements")
    func empty() {
        #expect(HomeGrid.place(spans: [], columns: 3).isEmpty)
    }

    // MARK: - Frames

    @Test("Columns are 1.35fr · 1fr · 1fr and, with the gaps, fill the width exactly")
    func columnWidths() {
        let c0 = Self.frame(P(row: 0, column: 0, span: 1))
        let c1 = Self.frame(P(row: 0, column: 1, span: 1))
        let c2 = Self.frame(P(row: 0, column: 2, span: 1))
        #expect(Self.close(c0.width + c1.width + c2.width + 2 * Self.gap, Self.width))
        #expect(Self.close(c0.width / c1.width, 1.35))
        #expect(Self.close(c1.width, c2.width))
        #expect(Self.close(c0.minX, 0))
        #expect(Self.close(c1.minX, c0.maxX + Self.gap))
        #expect(Self.close(c2.minX, c1.maxX + Self.gap))
        #expect(Self.close(c2.maxX, Self.width))
        for frame in [c0, c1, c2] {
            #expect(Self.close(frame.minY, 0))
            #expect(Self.close(frame.height, Self.rowHeight))
        }
    }

    @Test("A span-2 card at column 0 covers col 0 + gap + col 1")
    func spanTwoWidth() {
        let c0 = Self.frame(P(row: 0, column: 0, span: 1))
        let c1 = Self.frame(P(row: 0, column: 1, span: 1))
        let agents = Self.frame(P(row: 1, column: 0, span: 2))
        #expect(Self.close(agents.minX, 0))
        #expect(Self.close(agents.width, c0.width + Self.gap + c1.width))
        #expect(Self.close(agents.maxX, c1.maxX))
    }

    @Test("A span-2 card at column 1 covers cols 1–2 to the right edge")
    func spanTwoAtColumnOneFrame() {
        let c1 = Self.frame(P(row: 0, column: 1, span: 1))
        let c2 = Self.frame(P(row: 0, column: 2, span: 1))
        let card = Self.frame(P(row: 0, column: 1, span: 2))
        #expect(Self.close(card.minX, c1.minX))
        #expect(Self.close(card.width, c1.width + Self.gap + c2.width))
        #expect(Self.close(card.maxX, Self.width))
    }

    @Test("Row 1 starts at rowHeight + gap (212); row 2 at 424")
    func rowOffsets() {
        let row1 = Self.frame(P(row: 1, column: 2, span: 1))
        #expect(Self.close(row1.minY, 212))
        #expect(Self.close(row1.height, 200))
        #expect(Self.close(Self.frame(P(row: 2, column: 0, span: 1)).minY, 424))
    }

    @Test("A span-3 card is full width")
    func spanThreeFullWidth() {
        let card = Self.frame(P(row: 0, column: 0, span: 3))
        #expect(Self.close(card.minX, 0))
        #expect(Self.close(card.width, Self.width))
    }

    @Test("Spec layout frames: Shelf sits under Pomodoro, Agents under Now playing + Today")
    func specLayoutFrames() {
        let frames = HomeGrid.place(spans: Self.spans(without: []), columns: 3).map(Self.frame)
        let (media, today, pomodoro, agents, shelf) = (frames[0], frames[1], frames[2], frames[3], frames[4])
        #expect(Self.close(agents.minX, media.minX))
        #expect(Self.close(agents.maxX, today.maxX))
        #expect(Self.close(shelf.minX, pomodoro.minX))
        #expect(Self.close(shelf.width, pomodoro.width))
        #expect(Self.close(shelf.minY, pomodoro.maxY + Self.gap))
    }

    @Test("Equal weights split the width evenly")
    func equalWeights() {
        let frame = HomeGrid.frame(for: P(row: 0, column: 1, span: 1), weights: [1, 1, 1], width: 324, rowHeight: 100, gap: 12)
        #expect(Self.close(frame.minX, 112))
        #expect(Self.close(frame.width, 100))
    }
}
