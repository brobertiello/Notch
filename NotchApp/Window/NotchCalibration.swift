import SwiftUI

/// The owner's fine-tuning of the drawn notch so it lines up with the hardware notch (Settings ›
/// General › Notch alignment). The measured notch comes from the safe area, which is the menu
/// bar's height and can differ from the physical cut-out by a few points. Pure value type.
struct NotchCalibration: Codable, Equatable, Sendable {
    static let widthRange: ClosedRange<CGFloat> = -20...20
    static let heightRange: ClosedRange<CGFloat> = -10...10
    static let offsetRange: ClosedRange<CGFloat> = -10...10
    static let radiusRange: ClosedRange<CGFloat> = 0...20
    /// White level of the fill: 0 is pure black; a little grey can match a lit-up bezel.
    static let brightnessRange: ClosedRange<Double> = 0...0.2
    /// Half a point is one pixel on a Retina display.
    static let step: CGFloat = 0.5

    /// Points added to the measured width (split evenly between the sides).
    var width: CGFloat = 0
    /// Points added to the measured height (moves the bottom edge).
    var height: CGFloat = 0
    /// Points the notch moves right (negative: left).
    var offsetX: CGFloat = 0
    /// Closed-notch bottom corner radius.
    var bottomRadius: CGFloat = Theme.Radius.notchClosedBottom
    var brightness: Double = 0

    static let standard = NotchCalibration()

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        width = try container.decodeIfPresent(CGFloat.self, forKey: .width) ?? 0
        height = try container.decodeIfPresent(CGFloat.self, forKey: .height) ?? 0
        offsetX = try container.decodeIfPresent(CGFloat.self, forKey: .offsetX) ?? 0
        bottomRadius = try container.decodeIfPresent(CGFloat.self, forKey: .bottomRadius) ?? Theme.Radius.notchClosedBottom
        brightness = try container.decodeIfPresent(Double.self, forKey: .brightness) ?? 0
        self = clamped()
    }

    func clamped() -> NotchCalibration {
        var result = self
        result.width = width.clamped(to: Self.widthRange)
        result.height = height.clamped(to: Self.heightRange)
        result.offsetX = offsetX.clamped(to: Self.offsetRange)
        result.bottomRadius = bottomRadius.clamped(to: Self.radiusRange)
        result.brightness = brightness.clamped(to: Self.brightnessRange)
        return result
    }

    /// The notch fill: the `notch` token unless brightened.
    var fill: Color {
        brightness > 0 ? Color(.sRGB, white: brightness, opacity: 1) : Theme.Colors.notch
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}
