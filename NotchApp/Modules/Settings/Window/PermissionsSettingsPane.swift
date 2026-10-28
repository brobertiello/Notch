import SwiftUI

/// Settings › Permissions: live status of each permission, with deep links into System Settings.
struct PermissionsSettingsPane: View {
    let permissions: PermissionsStatus

    var body: some View {
        Form {
            Section {
                ForEach(permissions.items) { item in
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                            Text(item.purpose).font(.caption).foregroundStyle(.secondary)
                            StatusLabel(state: item.state)
                                .font(.caption)
                        }
                        Spacer()
                        Button("Open System Settings") { permissions.open(item) }
                            .accessibilityLabel("Open System Settings for \(item.title)")
                    }
                    .accessibilityElement(children: .contain)
                }
            } header: {
                HStack {
                    Text("Permissions")
                    Spacer()
                    Button { permissions.refresh() } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("Check permission status again")
                }
            } footer: {
                Text("Notch asks for each permission the first time a feature needs it. If the app is ad-hoc signed, macOS may forget grants (and ask again) after a rebuild.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct StatusLabel: View {
    let state: PermissionsStatus.State

    var body: some View {
        Label(text, systemImage: symbol)
            .foregroundStyle(style)
    }

    private var text: String {
        switch state {
        case .granted: "Granted"
        case .denied: "Not allowed"
        case .notAsked: "Not asked yet"
        case .unknown: "Asked when first used"
        }
    }

    private var symbol: String {
        switch state {
        case .granted: "checkmark.circle.fill"
        case .denied: "xmark.circle.fill"
        case .notAsked: "questionmark.circle"
        case .unknown: "clock"
        }
    }

    private var style: AnyShapeStyle {
        switch state {
        case .granted: AnyShapeStyle(.green)
        case .denied: AnyShapeStyle(.red)
        case .notAsked, .unknown: AnyShapeStyle(.secondary)
        }
    }
}
