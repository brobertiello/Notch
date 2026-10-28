import AppKit
import SwiftUI

/// Mirror page (SPEC §2.2 Mirror, Prototype `isMirror`): the camera area on the left, Start/Stop,
/// a note on when the camera runs, and the flip switch on the right. The camera never starts on
/// its own — only from the Start button — and `MirrorModule` stops it when the page goes away.
struct MirrorPage: View {
    let camera: CameraController

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Size.mirrorGap) {
            preview
            sideColumn
                .frame(width: Theme.Size.mirrorSideWidth)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        // The panel gives every page `Theme.Size.pageHeight`.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(Theme.Colors.textPrimary)
    }

    // MARK: Camera area

    private var preview: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        return ZStack {
            shape.fill(Theme.Colors.mirrorPreviewBg)
            if camera.state == .running {
                CameraPreview(camera: camera)
                    .accessibilityLabel(camera.mirrored ? "Camera preview, mirrored" : "Camera preview")
            } else {
                placeholder
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(shape)
    }

    private var placeholder: some View {
        VStack(spacing: Theme.Spacing.md) {
            Image(systemName: "video")
                .font(Theme.Fonts.ui(Theme.Size.mirrorGlyph, weight: .light))
                .accessibilityHidden(true)
            Text(placeholderText)
                .font(Theme.Fonts.body)
                .multilineTextAlignment(.center)
            if camera.state == .denied {
                Button("Open Privacy Settings", action: openCameraPrivacySettings)
                    .buttonStyle(PeekButtonStyle())
                    .accessibilityLabel("Open Camera privacy settings")
            }
        }
        .foregroundStyle(Theme.Colors.textTertiary)
        .padding(.horizontal, Theme.Spacing.xxl)
        .accessibilityElement(children: .contain)
    }

    private var placeholderText: String {
        switch camera.state {
        case .off, .running: "Camera is off"
        case .starting: "Starting camera…"
        case .denied: "Camera access is off — allow it in System Settings › Privacy & Security › Camera"
        case .unavailable: "No camera found"
        case .failed: "The camera stopped unexpectedly — press Start to try again"
        }
    }

    private func openCameraPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Side column

    private var isOn: Bool { camera.state == .running || camera.state == .starting }

    private var sideColumn: some View {
        VStack(spacing: Theme.Spacing.md) {
            Button(isOn ? "Stop camera" : "Start camera") { camera.toggle() }
                .buttonStyle(MirrorButtonStyle())
                .accessibilityLabel(isOn ? "Stop camera" : "Start camera")

            Text("Camera starts only while this page is open and stops when the notch closes, so the green light never lingers.")
                .font(Theme.Fonts.small)
                .foregroundStyle(Theme.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.Spacing.lg)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.innerCard, style: .continuous)
                    .fill(Theme.Colors.surface))

            HStack(spacing: Theme.Spacing.md) {
                Text("Flip horizontally").font(Theme.Fonts.small)
                    .accessibilityHidden(true) // the toggle carries the same label
                Spacer(minLength: 0)
                Toggle("Flip horizontally", isOn: Bindable(camera).mirrored)
                    .labelsHidden()
                    .toggleStyle(NotchSwitchStyle())
            }
            .padding(Theme.Spacing.lg)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.innerCard, style: .continuous)
                .fill(Theme.Colors.surface))
        }
    }
}

/// Full-width chip-filled block button (Start/Stop camera).
private struct MirrorButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.innerCard, style: .continuous)
        configuration.label
            .font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
            .foregroundStyle(Theme.Colors.textPrimary)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .padding(Theme.Spacing.lg)
            .background(shape.fill(Theme.Colors.chip))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(shape)
    }
}
