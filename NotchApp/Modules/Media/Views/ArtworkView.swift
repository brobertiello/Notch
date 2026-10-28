import SwiftUI

/// Album art clipped to a rounded square; a music note on `placeholderFill` when there is none.
struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat
    let cornerRadius: CGFloat
    var placeholderFill = Theme.Colors.surfaceRaised

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    placeholderFill
                    Image(systemName: "music.note")
                        .font(Theme.Fonts.ui(size * 0.4, weight: .medium))
                        .foregroundStyle(Theme.Colors.textTertiary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
    }
}
