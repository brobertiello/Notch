import SwiftUI

extension View {
    /// Fades the bottom edge out, so a row a scrolling list cuts in half reads as "more below"
    /// rather than as a clipped line.
    func bottomFade(_ height: CGFloat = Theme.Size.scrollFade) -> some View {
        mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: height)
            }
        }
    }
}
