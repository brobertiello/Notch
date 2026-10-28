import CoreGraphics
import Testing
@testable import Notch

/// Spec: SPEC §1 (state sizes) / §1.1 (ear widths) / §2.1 (40 pt header), design/tokens.json.
/// Expected values are written as literals from tokens.json on purpose, so these tests also
/// catch a drift between `Theme.swift` and the tokens.
@Suite("NotchLayout")
struct NotchLayoutTests {
    static let macBookNotch = CGSize(width: 186, height: 32)
    static let virtualNotch = CGSize(width: 190, height: 32)

    // MARK: - Tokens feeding the layout

    @Test("Theme sizes match design/tokens.json")
    func themeMatchesTokens() {
        #expect(Theme.Size.panelWidth == 840)
        #expect(Theme.Size.dragTargetWidth == 460)
        #expect(Theme.Size.dragTargetHeight == 116)
        #expect(Theme.Size.headerHeight == 40)
        #expect(Theme.Size.pageHeight == 430)
        #expect(Theme.Size.panelPaddingBottom == 20)
        #expect(Theme.Size.panelPaddingSides == 20)
        #expect(Theme.Spacing.md == 10)
        #expect(Theme.Size.closedWidthMusic == 290)
        #expect(Theme.Size.closedWidthTimer == 300)
        #expect(Theme.Size.closedWidthAgentDone == 400)
        #expect(Theme.Size.closedWidthAgentNeedsYou == 470)
        #expect(Theme.Radius.notchClosedBottom == 12)
        #expect(Theme.Radius.dragTargetBottom == 22)
        #expect(Theme.Radius.panelBottom == 30)
    }

    // MARK: - Closed

    @Test("Closed with no activity is exactly the notch", arguments: [macBookNotch, virtualNotch, CGSize(width: 200, height: 38)])
    func closedIdleIsNotch(notch: CGSize) {
        #expect(NotchLayout.shapeSize(mode: .closed, notchSize: notch, activityWidth: nil) == notch)
    }

    /// SPEC §1.1 widths: needs-you 470, done 400, timer 300, music 290.
    @Test("Closed with an activity widens to the activity width, keeps notch height",
          arguments: [CGFloat(290), 300, 400, 470])
    func closedWithActivity(width: CGFloat) {
        let size = NotchLayout.shapeSize(mode: .closed, notchSize: Self.macBookNotch, activityWidth: width)
        #expect(size == CGSize(width: width, height: 32))
    }

    @Test("Ears never make the shape narrower than the notch",
          arguments: [CGFloat(0), 100, 185, 186])
    func earsNeverNarrowerThanNotch(width: CGFloat) {
        let size = NotchLayout.shapeSize(mode: .closed, notchSize: Self.macBookNotch, activityWidth: width)
        #expect(size == Self.macBookNotch)
    }

    @Test("Closed height follows a taller notch")
    func closedHeightFollowsNotch() {
        let notch = CGSize(width: 200, height: 38)
        #expect(NotchLayout.shapeSize(mode: .closed, notchSize: notch, activityWidth: 470) == CGSize(width: 470, height: 38))
    }

    // MARK: - Drag target

    @Test("Drag target is 460×116", arguments: [macBookNotch, virtualNotch, CGSize(width: 200, height: 38)])
    func dragTarget(notch: CGSize) {
        #expect(NotchLayout.shapeSize(mode: .dragTarget, notchSize: notch, activityWidth: nil) == CGSize(width: 460, height: 116))
    }

    @Test("Drag target ignores the live-activity width")
    func dragTargetIgnoresActivity() {
        #expect(NotchLayout.shapeSize(mode: .dragTarget, notchSize: Self.macBookNotch, activityWidth: 470) == CGSize(width: 460, height: 116))
    }

    // MARK: - Expanded

    /// SPEC §1: "≈840 pt wide, height fits content (≈500 pt)". Prototype: header 40 + gap 10
    /// (spacing.md) + page 430 + bottom padding 20 = 500.
    // MARK: - Peek (hover preview)

    @Test("Peek is 420×100 with no activity", arguments: [macBookNotch, virtualNotch])
    func peekIdle(notch: CGSize) {
        #expect(NotchLayout.shapeSize(mode: .peek, notchSize: notch, activityWidth: nil) == CGSize(width: 420, height: 100))
    }

    @Test("Peek is never narrower than the ears it grows out of",
          arguments: [(CGFloat(290), CGFloat(420)), (400, 420), (470, 470)])
    func peekCoversEars(activityWidth: CGFloat, expectedWidth: CGFloat) {
        let size = NotchLayout.shapeSize(mode: .peek, notchSize: Self.macBookNotch, activityWidth: activityWidth)
        #expect(size == CGSize(width: expectedWidth, height: 100))
    }

    @Test("Peek sits between closed and expanded")
    func peekIsIntermediate() {
        let notch = Self.macBookNotch
        let closed = NotchLayout.shapeSize(mode: .closed, notchSize: notch, activityWidth: 290)
        let peek = NotchLayout.shapeSize(mode: .peek, notchSize: notch, activityWidth: 290)
        let expanded = NotchLayout.shapeSize(mode: .expanded, notchSize: notch, activityWidth: 290)
        #expect(closed.width < peek.width && peek.width < expanded.width)
        #expect(closed.height < peek.height && peek.height < expanded.height)
        #expect(NotchLayout.bottomRadius(mode: .peek) == 22)
    }

    @Test("Expanded is 840×500 for a normal notch")
    func expandedSize() {
        #expect(NotchLayout.expandedHeight(notchSize: Self.macBookNotch) == 500)
        #expect(NotchLayout.shapeSize(mode: .expanded, notchSize: Self.macBookNotch, activityWidth: nil) == CGSize(width: 840, height: 500))
        #expect(NotchLayout.shapeSize(mode: .expanded, notchSize: Self.macBookNotch, activityWidth: 470) == CGSize(width: 840, height: 500))
    }

    @Test("Header height is 40, or the notch height if the notch is taller",
          arguments: [(CGFloat(0), CGFloat(40)), (32, 40), (38, 40), (40, 40), (44, 44), (50, 50)])
    func headerHeight(notchHeight: CGFloat, expected: CGFloat) {
        #expect(NotchLayout.headerHeight(notchSize: CGSize(width: 190, height: notchHeight)) == expected)
    }

    @Test("Expanded height grows with a notch taller than the header",
          arguments: [(CGFloat(32), CGFloat(500)), (40, 500), (44, 504), (50, 510)])
    func expandedHeightRespectsTallNotch(notchHeight: CGFloat, expected: CGFloat) {
        let notch = CGSize(width: 190, height: notchHeight)
        #expect(NotchLayout.expandedHeight(notchSize: notch) == expected)
        #expect(NotchLayout.shapeSize(mode: .expanded, notchSize: notch, activityWidth: nil).height == expected)
        // Page area below the header (gap + page + bottom padding) is fixed.
        #expect(NotchLayout.expandedHeight(notchSize: notch) - NotchLayout.headerHeight(notchSize: notch) == 460)
    }

    // MARK: - Radii

    @Test("Bottom radius per mode", arguments: [(NotchMode.closed, CGFloat(12)), (.dragTarget, 22), (.expanded, 30)])
    func bottomRadius(mode: NotchMode, expected: CGFloat) {
        #expect(NotchLayout.bottomRadius(mode: mode) == expected)
    }

    @Test("Bottom radius grows closed → drag target → expanded")
    func bottomRadiusOrdering() {
        #expect(NotchLayout.bottomRadius(mode: .closed) < NotchLayout.bottomRadius(mode: .dragTarget))
        #expect(NotchLayout.bottomRadius(mode: .dragTarget) < NotchLayout.bottomRadius(mode: .expanded))
    }

    // MARK: - Header

    /// (840 − 2·20 − notchWidth) / 2
    @Test("Header side width beside the camera housing",
          arguments: [(CGFloat(190), CGFloat(305)), (186, 307), (200, 300), (0, 400)])
    func headerSideWidth(notchWidth: CGFloat, expected: CGFloat) {
        #expect(NotchLayout.headerSideWidth(notchWidth: notchWidth) == expected)
    }

    @Test("Header sides + notch + side padding fill the panel width")
    func headerSidesFillPanel() {
        let notchWidth: CGFloat = 186
        let side = NotchLayout.headerSideWidth(notchWidth: notchWidth)
        #expect(2 * side + notchWidth + 2 * 20 == 840)
    }

    @Test("Header side width never goes negative", arguments: [CGFloat(800), 900])
    func headerSideWidthClamped(notchWidth: CGFloat) {
        #expect(NotchLayout.headerSideWidth(notchWidth: notchWidth) == 0)
    }
}
