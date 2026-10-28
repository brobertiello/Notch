import SwiftUI

/// Settings › General › Notch alignment: nudges the drawn notch onto the hardware notch. Changes
/// apply live to the closed notch at the top of the screen.
struct NotchAlignmentSection: View {
    @Bindable var settings: SettingsStore

    var body: some View {
        Section {
            Toggle("Highlight the notch while adjusting", isOn: $settings.highlightNotch)
            row("Width", \.width, NotchCalibration.widthRange)
            row("Height", \.height, NotchCalibration.heightRange)
            row("Horizontal position", \.offsetX, NotchCalibration.offsetRange)
            row("Corner radius", \.bottomRadius, NotchCalibration.radiusRange, signed: false)
            LabeledContent("Brightness") {
                HStack {
                    Slider(value: $settings.notchCalibration.brightness, in: NotchCalibration.brightnessRange)
                    Text(settings.notchCalibration.brightness, format: .percent.precision(.fractionLength(1)))
                        .monospacedDigit()
                        .frame(width: 52, alignment: .trailing)
                }
            }
            HStack {
                Spacer()
                Button("Reset to Measured") { settings.notchCalibration = .standard }
                    .disabled(settings.notchCalibration == .standard)
            }
        } header: {
            Text("Notch alignment")
        } footer: {
            Text("Turn on the highlight, then grow each size until color shows past the camera housing and back off one step. Black is already as dark as the display goes; brightness only lifts it toward grey.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .onDisappear { settings.highlightNotch = false }
    }

    private func row(_ title: String, _ keyPath: WritableKeyPath<NotchCalibration, CGFloat>,
                     _ range: ClosedRange<CGFloat>, signed: Bool = true) -> some View {
        let value = Binding(get: { settings.notchCalibration[keyPath: keyPath] },
                            set: { settings.notchCalibration[keyPath: keyPath] = Self.snapped($0).clamped(to: range) })
        return LabeledContent(title) {
            HStack {
                // No `step:` — it draws a tick mark per half point. The binding snaps instead.
                Slider(value: value, in: range)
                Stepper(title, value: value, in: range, step: NotchCalibration.step)
                    .labelsHidden()
                Text(Self.points(value.wrappedValue, signed: signed))
                    .monospacedDigit()
                    .frame(width: 52, alignment: .trailing)
            }
        }
    }

    private static func snapped(_ value: CGFloat) -> CGFloat {
        (value / NotchCalibration.step).rounded() * NotchCalibration.step
    }

    private static func points(_ value: CGFloat, signed: Bool) -> String {
        let number = String(format: "%.1f", Double(value))
        return signed && value > 0 ? "+\(number) pt" : "\(number) pt"
    }
}
