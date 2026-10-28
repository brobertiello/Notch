import AppKit
import SwiftUI

/// Equalizer bars driven by Core Animation, so the motion runs in the render server and
/// SwiftUI does no per-frame work. Paused (or Reduce Motion) → static bars.
struct WaveformView: NSViewRepresentable {
    var barCount: Int
    var color: Color
    var maxHeight: CGFloat
    var barWidth: CGFloat = Theme.Size.mediaWaveformEarBar
    var spacing: CGFloat = Theme.Size.mediaWaveformEarGap
    var isPlaying: Bool

    private var barLayout: WaveformNSView.BarLayout {
        .init(barCount: max(0, barCount), barWidth: barWidth, spacing: spacing, maxHeight: maxHeight)
    }

    func makeNSView(context: Context) -> WaveformNSView {
        WaveformNSView()
    }

    func updateNSView(_ view: WaveformNSView, context: Context) {
        view.update(layout: barLayout, color: NSColor(color).cgColor, isPlaying: isPlaying)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: WaveformNSView, context: Context) -> CGSize? {
        CGSize(width: barLayout.width, height: maxHeight)
    }
}

final class WaveformNSView: NSView {
    struct BarLayout: Equatable {
        var barCount: Int
        var barWidth: CGFloat
        var spacing: CGFloat
        var maxHeight: CGFloat

        var width: CGFloat { CGFloat(barCount) * barWidth + CGFloat(max(0, barCount - 1)) * spacing }
    }

    private static let animationKey = "wave"
    /// Resting heights (fraction of max), from the prototype's Media page waveform.
    private static let restPattern: [CGFloat] = [0.33, 0.73, 0.47, 1.0, 0.4, 0.67, 0.27, 0.8, 0.53]
    private static let lowFraction: CGFloat = 0.2

    private var barLayout: BarLayout?
    private var bars: [CALayer] = []
    private var isPlaying = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(layout newLayout: BarLayout, color: CGColor, isPlaying newIsPlaying: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        var needsAnimationPass = newIsPlaying != isPlaying
        if newLayout != barLayout {
            barLayout = newLayout
            rebuildBars()
            needsAnimationPass = true
        }
        for bar in bars where bar.backgroundColor != color {
            bar.backgroundColor = color
        }
        isPlaying = newIsPlaying
        if needsAnimationPass { applyAnimations() }
    }

    override func layout() {
        super.layout()
        positionBars()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAnimations()
    }

    private func rebuildBars() {
        bars.forEach { $0.removeFromSuperlayer() }
        guard let layout = barLayout, let host = layer else { bars = []; return }
        bars = (0..<layout.barCount).map { index in
            let bar = CALayer()
            bar.anchorPoint = CGPoint(x: 0.5, y: 0)
            bar.cornerRadius = layout.barWidth / 2
            bar.bounds = CGRect(x: 0, y: 0, width: layout.barWidth, height: restHeight(index, layout))
            host.addSublayer(bar)
            return bar
        }
        positionBars()
    }

    private func positionBars() {
        guard let layout = barLayout else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let originX = (bounds.width - layout.width) / 2
        let baseY = (bounds.height - layout.maxHeight) / 2
        for (index, bar) in bars.enumerated() {
            let x = originX + CGFloat(index) * (layout.barWidth + layout.spacing) + layout.barWidth / 2
            bar.position = CGPoint(x: x, y: baseY)
        }
        CATransaction.commit()
    }

    private func applyAnimations() {
        guard let layout = barLayout else { return }
        let animate = isPlaying && window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for (index, bar) in bars.enumerated() {
            guard animate else {
                bar.removeAnimation(forKey: Self.animationKey)
                continue
            }
            guard bar.animation(forKey: Self.animationKey) == nil else { continue }
            bar.add(animation(index, layout), forKey: Self.animationKey)
        }
    }

    private func animation(_ index: Int, _ layout: BarLayout) -> CABasicAnimation {
        // Golden-ratio spread so neighbouring bars get unrelated speeds and phases.
        let spread = (Double(index) * 0.618).truncatingRemainder(dividingBy: 1)
        let phase = (Double(index) * 0.414).truncatingRemainder(dividingBy: 1)
        let duration = Theme.Motion.waveformBarMin + (Theme.Motion.waveformBarMax - Theme.Motion.waveformBarMin) * spread

        let animation = CABasicAnimation(keyPath: "bounds.size.height")
        animation.fromValue = layout.maxHeight * Self.lowFraction
        animation.toValue = layout.maxHeight * (0.5 + 0.5 * Self.rest(index))
        animation.duration = duration
        animation.timeOffset = duration * phase
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.isRemovedOnCompletion = false
        return animation
    }

    private static func rest(_ index: Int) -> CGFloat {
        restPattern[index % restPattern.count]
    }

    private func restHeight(_ index: Int, _ layout: BarLayout) -> CGFloat {
        layout.maxHeight * Self.rest(index)
    }
}
