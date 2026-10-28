import SwiftUI

/// Settings › Shelf: how long files stay, and clearing it.
struct ShelfSettingsPane: View {
    let module: ShelfModule

    @State private var confirmClear = false

    private static let choices: [Double] = [1, 6, 12, 24, 48, 168]

    var body: some View {
        Form {
            Section {
                Picker("Keep files for", selection: hours) {
                    ForEach(choices, id: \.self) { value in
                        Text(Self.label(value)).tag(value)
                    }
                }
                Stepper(value: hours, in: 1...168, step: 1) {
                    LabeledContent("Custom", value: Self.label(module.lifetimeHours))
                }
            } header: {
                Text("Lifetime")
            } footer: {
                Text("Files are removed from the shelf this long after they were added. Changes apply right away.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("On the shelf", value: module.store.items.count == 1 ? "1 item" : "\(module.store.items.count) items")
                Button("Clear Shelf…", role: .destructive) { confirmClear = true }
                    .disabled(module.store.items.isEmpty)
                    .confirmationDialog("Clear the shelf?", isPresented: $confirmClear) {
                        Button("Clear Shelf", role: .destructive) { module.store.clear() }
                    } message: {
                        Text("Everything on the shelf is deleted from Notch’s storage. This can’t be undone.")
                    }
            }
        }
        .formStyle(.grouped)
    }

    private var hours: Binding<Double> {
        Binding(get: { module.lifetimeHours.rounded() }, set: { module.lifetimeHours = min(168, max(1, $0)) })
    }

    /// The picker shows the common choices, plus the current value when it's a custom one.
    private var choices: [Double] {
        let current = module.lifetimeHours.rounded()
        return Self.choices.contains(current) ? Self.choices : (Self.choices + [current]).sorted()
    }

    private static func label(_ hours: Double) -> String {
        let whole = Int(hours.rounded())
        switch whole {
        case 168: return "1 week"
        case 24: return "1 day"
        case let h where h % 24 == 0: return "\(h / 24) days"
        case 1: return "1 hour"
        default: return "\(whole) hours"
        }
    }
}
