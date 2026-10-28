import SwiftUI

/// Content of the drag-target shape (SPEC §1, Ears.dc.html "Dragging a file"): "Keep on Shelf"
/// and "AirDrop" side by side below the camera band. Purely presentational — the AppKit layer
/// tracks the drag, sets `zone`, and performs the drop.
struct DragTargetView: View {
    let zone: DropZone?
    let notchHeight: CGFloat

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            DropZoneTile(kind: .keepOnShelf, current: zone)
            DropZoneTile(kind: .airDrop, current: zone)
        }
        .padding(.top, notchHeight + Theme.Size.dropZoneCameraGap)
        .padding([.horizontal, .bottom], Theme.Size.dropZoneInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(Theme.Motion.switchAnimation, value: zone)
        .allowsHitTesting(false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Drop targets")
    }
}

private struct DropZoneTile: View {
    let kind: DropZone
    let current: DropZone?

    private var isActive: Bool { current == kind }
    private var isDimmed: Bool { current != nil && current != kind }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.innerCard, style: .continuous)
        HStack(spacing: Theme.Size.shelfPreviewGap) {
            Image(systemName: symbol)
                .font(Theme.Fonts.ui(Theme.Size.dropZoneGlyph))
            Text(label)
                .font(Theme.Fonts.ui(Theme.FontSize.body, weight: isActive ? .semibold : .regular))
                .lineLimit(1)
        }
        .foregroundStyle(foreground)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(background))
        .overlay(shape.strokeBorder(border, style: stroke))
        .scaleEffect(isActive ? Theme.Size.dropZoneActiveScale : 1)
        .opacity(isDimmed ? Theme.Size.dropZoneInactiveOpacity : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var label: String {
        switch kind {
        case .keepOnShelf: "Keep on Shelf"
        case .airDrop: "AirDrop"
        }
    }

    private var symbol: String {
        switch kind {
        case .keepOnShelf: "tray.and.arrow.down"
        case .airDrop: "dot.radiowaves.up.forward"
        }
    }

    private var foreground: Color {
        switch kind {
        case .keepOnShelf: Theme.Colors.textPrimary
        case .airDrop: Theme.Colors.airdropText
        }
    }

    private var background: Color {
        switch kind {
        case .keepOnShelf: isActive ? Theme.Colors.dropZoneBgActive : Theme.Colors.dropZoneBg
        case .airDrop: isActive ? Theme.Colors.airdropActiveBg : Theme.Colors.airdropBg
        }
    }

    private var border: Color {
        switch kind {
        case .keepOnShelf: isActive ? Theme.Colors.dropZoneBorderActive : Theme.Colors.dropZoneBorder
        case .airDrop: isActive ? Theme.Colors.airdropActiveBorder : Theme.Colors.airdropBorder
        }
    }

    private var stroke: StrokeStyle {
        switch kind {
        case .keepOnShelf:
            StrokeStyle(lineWidth: Theme.Size.shelfBorderWidth,
                        dash: [Theme.Size.shelfDashLength, Theme.Size.shelfDashGap])
        case .airDrop:
            StrokeStyle(lineWidth: Theme.Size.shelfBorderWidth)
        }
    }
}
