import CoreGraphics
import Testing
@testable import Notch

/// Spec: ARCHITECTURE §2 (`NotchGeometry`) and SPEC §1 ("Closed / idle — exactly the hardware notch,
/// ≈190×32 pt, measured at runtime"; "the panel's top edge is flush with the screen top").
///
/// All numbers are AppKit screen coordinates (origin bottom-left, y up).
@Suite("NotchGeometry")
struct NotchGeometryTests {

    // MARK: - Hardware notch detection & measurement

    struct NotchedScreen: Sendable, CustomTestStringConvertible {
        let name: String
        let frame: CGRect
        let safeTop: CGFloat
        let auxLeft: CGFloat
        let auxRight: CGFloat
        let expectedWidth: CGFloat

        var testDescription: String { name }
    }

    static let notchedScreens: [NotchedScreen] = [
        // 14" MacBook Pro at default "looks like 1512×982".
        NotchedScreen(name: "14in MBP 1512x982", frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                      safeTop: 32, auxLeft: 663, auxRight: 663, expectedWidth: 186),
        // Same panel but with a taller safe area (e.g. scaled resolution).
        NotchedScreen(name: "14in MBP safeTop 38", frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                      safeTop: 38, auxLeft: 656, auxRight: 656, expectedWidth: 200),
        // 13" MacBook Air at 1470×956.
        NotchedScreen(name: "13in MBA 1470x956", frame: CGRect(x: 0, y: 0, width: 1470, height: 956),
                      safeTop: 32, auxLeft: 640, auxRight: 640, expectedWidth: 190),
        // Fractional auxiliary widths still produce an exact notch width.
        NotchedScreen(name: "fractional aux", frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                      safeTop: 32, auxLeft: 662.5, auxRight: 662.5, expectedWidth: 187),
    ]

    @Test("Notched MacBook: notch width = frame − aux areas, height = safe-area top", arguments: notchedScreens)
    func measuresHardwareNotch(_ s: NotchedScreen) {
        let g = NotchGeometry(screenFrame: s.frame, safeAreaTop: s.safeTop,
                              auxiliaryTopLeftWidth: s.auxLeft, auxiliaryTopRightWidth: s.auxRight)
        #expect(g.hasHardwareNotch)
        #expect(g.notchSize == CGSize(width: s.expectedWidth, height: s.safeTop))
        #expect(g.screenFrame == s.frame)
        // Symmetric aux areas → notch centered on the screen.
        #expect(g.notchMidX == s.frame.midX)
    }

    @Test("Hardware notch rect sits flush with the top edge, between the two aux areas")
    func hardwareNotchRect() {
        let g = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
                              auxiliaryTopLeftWidth: 663, auxiliaryTopRightWidth: 663)
        #expect(g.notchRect == CGRect(x: 663, y: 950, width: 186, height: 32))
        #expect(g.notchRect.maxY == 982)
    }

    @Test("Asymmetric aux areas move notchMidX off the screen center")
    func asymmetricAuxAreas() {
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let g = NotchGeometry(screenFrame: frame, safeAreaTop: 32,
                              auxiliaryTopLeftWidth: 650, auxiliaryTopRightWidth: 676)
        #expect(g.hasHardwareNotch)
        #expect(g.notchSize == CGSize(width: 186, height: 32))
        #expect(g.notchMidX == 743) // 650 + 186/2; screen center is 756
        #expect(g.notchMidX != frame.midX)
        // The notch rect is exactly the gap between the aux areas.
        #expect(g.notchRect == CGRect(x: 650, y: 950, width: 186, height: 32))
    }

    @Test("Screen with a non-zero origin (external display arrangement)")
    func nonZeroOrigin() {
        let frame = CGRect(x: -1920, y: 200, width: 1512, height: 982)
        let g = NotchGeometry(screenFrame: frame, safeAreaTop: 32,
                              auxiliaryTopLeftWidth: 663, auxiliaryTopRightWidth: 663)
        #expect(g.hasHardwareNotch)
        #expect(g.notchSize == CGSize(width: 186, height: 32))
        #expect(g.notchMidX == -1164) // -1920 + 663 + 186/2
        #expect(g.notchMidX == frame.midX)
        #expect(g.notchRect == CGRect(x: -1257, y: 1150, width: 186, height: 32))

        let panel = g.topCenteredRect(size: CGSize(width: 840, height: 490))
        #expect(panel == CGRect(x: -1584, y: 692, width: 840, height: 490))
        #expect(panel.maxY == frame.maxY)
    }

    @Test("Asymmetric aux areas on a non-zero-origin screen")
    func asymmetricNonZeroOrigin() {
        let frame = CGRect(x: 1512, y: -300, width: 1512, height: 982)
        let g = NotchGeometry(screenFrame: frame, safeAreaTop: 32,
                              auxiliaryTopLeftWidth: 650, auxiliaryTopRightWidth: 676)
        #expect(g.notchMidX == 2255) // 1512 + 650 + 186/2
        #expect(g.notchRect == CGRect(x: 2162, y: 650, width: 186, height: 32))
    }

    // MARK: - No notch → virtual notch

    struct NoNotchCase: Sendable, CustomTestStringConvertible {
        let name: String
        let safeTop: CGFloat
        let auxLeft: CGFloat?
        let auxRight: CGFloat?
        var testDescription: String { name }
    }

    static let noNotchCases: [NoNotchCase] = [
        NoNotchCase(name: "safeTop 0, aux present (below-notch menu bar mode)", safeTop: 0, auxLeft: 663, auxRight: 663),
        NoNotchCase(name: "safeTop 0, aux nil (plain external display)", safeTop: 0, auxLeft: nil, auxRight: nil),
        NoNotchCase(name: "safeTop > 0, both aux nil", safeTop: 32, auxLeft: nil, auxRight: nil),
        NoNotchCase(name: "safeTop > 0, left aux nil", safeTop: 32, auxLeft: nil, auxRight: 663),
        NoNotchCase(name: "safeTop > 0, right aux nil", safeTop: 32, auxLeft: 663, auxRight: nil),
        NoNotchCase(name: "aux areas cover the whole width", safeTop: 32, auxLeft: 756, auxRight: 756),
        NoNotchCase(name: "aux areas wider than the screen", safeTop: 32, auxLeft: 800, auxRight: 800),
    ]

    @Test("No hardware notch → virtual 190×32 notch centered on the screen", arguments: noNotchCases)
    func noNotch(_ c: NoNotchCase) {
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let g = NotchGeometry(screenFrame: frame, safeAreaTop: c.safeTop,
                              auxiliaryTopLeftWidth: c.auxLeft, auxiliaryTopRightWidth: c.auxRight)
        #expect(!g.hasHardwareNotch)
        #expect(g.notchSize == CGSize(width: 190, height: 32))
        #expect(g.notchMidX == frame.midX)
    }

    @Test("Virtual notch constant is 190×32")
    func virtualNotchConstant() {
        #expect(NotchGeometry.virtualNotchSize == CGSize(width: 190, height: 32))
    }

    @Test("Virtual notch on an external 1920×1080 display placed left of the laptop")
    func virtualNotchOnExternalDisplay() {
        let frame = CGRect(x: -1920, y: 200, width: 1920, height: 1080)
        let g = NotchGeometry(screenFrame: frame, safeAreaTop: 0,
                              auxiliaryTopLeftWidth: nil, auxiliaryTopRightWidth: nil)
        #expect(!g.hasHardwareNotch)
        #expect(g.notchMidX == -960)
        #expect(g.notchRect == CGRect(x: -1055, y: 1248, width: 190, height: 32))
    }

    // MARK: - topCenteredRect

    @Test("topCenteredRect is flush with the top and centered on the notch",
          arguments: [CGSize(width: 186, height: 32), CGSize(width: 290, height: 32),
                      CGSize(width: 460, height: 116), CGSize(width: 840, height: 490)])
    func topCenteredRectCentered(size: CGSize) {
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let g = NotchGeometry(screenFrame: frame, safeAreaTop: 32,
                              auxiliaryTopLeftWidth: 663, auxiliaryTopRightWidth: 663)
        let r = g.topCenteredRect(size: size)
        #expect(r.size == size)
        #expect(r.maxY == frame.maxY)
        #expect(r.midX == g.notchMidX)
        #expect(r.minX >= frame.minX)
        #expect(r.maxX <= frame.maxX)
    }

    @Test("topCenteredRect is clamped to the left edge when the notch is far left")
    func topCenteredRectClampedLeft() {
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        // Notch midX = 100 + 93 = 193; an 840-wide rect would start at -227.
        let g = NotchGeometry(screenFrame: frame, safeAreaTop: 32,
                              auxiliaryTopLeftWidth: 100, auxiliaryTopRightWidth: 1226)
        let r = g.topCenteredRect(size: CGSize(width: 840, height: 490))
        #expect(r == CGRect(x: 0, y: 492, width: 840, height: 490))
    }

    @Test("topCenteredRect is clamped to the right edge when the notch is far right")
    func topCenteredRectClampedRight() {
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        // Notch midX = 1226 + 93 = 1319; an 840-wide rect would end at 1739.
        let g = NotchGeometry(screenFrame: frame, safeAreaTop: 32,
                              auxiliaryTopLeftWidth: 1226, auxiliaryTopRightWidth: 100)
        let r = g.topCenteredRect(size: CGSize(width: 840, height: 490))
        #expect(r == CGRect(x: 672, y: 492, width: 840, height: 490))
        #expect(r.maxX == frame.maxX)
    }

    @Test("Clamping respects a non-zero screen origin")
    func topCenteredRectClampedWithOrigin() {
        let frame = CGRect(x: -1920, y: 200, width: 1512, height: 982)
        let left = NotchGeometry(screenFrame: frame, safeAreaTop: 32,
                                 auxiliaryTopLeftWidth: 100, auxiliaryTopRightWidth: 1226)
        let l = left.topCenteredRect(size: CGSize(width: 840, height: 490))
        #expect(l.minX == frame.minX)
        #expect(l.maxY == frame.maxY)

        let right = NotchGeometry(screenFrame: frame, safeAreaTop: 32,
                                  auxiliaryTopLeftWidth: 1226, auxiliaryTopRightWidth: 100)
        let r = right.topCenteredRect(size: CGSize(width: 840, height: 490))
        #expect(r.maxX == frame.maxX)
        #expect(r.maxY == frame.maxY)
    }

    @Test("Equatable: same inputs → equal geometry")
    func equatable() {
        let a = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
                              auxiliaryTopLeftWidth: 663, auxiliaryTopRightWidth: 663)
        let b = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
                              auxiliaryTopLeftWidth: 663, auxiliaryTopRightWidth: 663)
        let c = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 0,
                              auxiliaryTopLeftWidth: 663, auxiliaryTopRightWidth: 663)
        #expect(a == b)
        #expect(a != c)
    }
}
