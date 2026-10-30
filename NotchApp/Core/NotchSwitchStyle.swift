import SwiftUI

/// Switch matching the prototype (`size.switch` tokens).
struct NotchSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().fill(configuration.isOn ? Theme.Colors.switchOn : Theme.Colors.switchOff)
                Circle().fill(Theme.Colors.switchKnob)
                    .frame(width: Theme.Size.switchKnob, height: Theme.Size.switchKnob)
                    .padding((Theme.Size.switchHeight - Theme.Size.switchKnob) / 2)
            }
            .frame(width: Theme.Size.switchWidth, height: Theme.Size.switchHeight)
            .animation(Theme.Motion.switchAnimation, value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}
