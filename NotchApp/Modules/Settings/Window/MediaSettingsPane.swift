import SwiftUI

/// Settings › Media: which now-playing source is active (chosen automatically).
struct MediaSettingsPane: View {
    let controller: MediaController

    var body: some View {
        Form {
            Section {
                LabeledContent("Now-playing source", value: Self.label(controller.backend))
            } footer: {
                Text("Notch uses the system now-playing feed when it works, which covers any player including browsers. If it doesn't, it falls back to Spotify and Music notifications only.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private static func label(_ backend: MediaBackend) -> String {
        switch backend {
        case .starting: "Starting…"
        case .adapter: "System now-playing (MediaRemote)"
        case .playerNotifications: "Spotify/Music notifications (fallback)"
        }
    }
}
