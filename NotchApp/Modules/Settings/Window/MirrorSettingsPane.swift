import SwiftUI

/// Settings › Mirror: preview orientation.
struct MirrorSettingsPane: View {
    @Bindable var camera: CameraController

    var body: some View {
        Form {
            Section {
                Toggle("Flip horizontally", isOn: $camera.mirrored)
            } footer: {
                Text("On, the preview behaves like a mirror. The camera only runs while the Mirror page is on screen.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
