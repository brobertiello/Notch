import SwiftUI

/// Content of the drag-target shape (SPEC §1, Ears.dc.html "Dragging a file"): "Keep on Shelf"
/// and "AirDrop" side by side below the camera band, plus Zip and To JPEG / Compress when the
/// dragged files allow. Purely presentational — the AppKit layer tracks the drag, sets `zone`,
/// and performs the drop.
struct DragTargetView: View {
    let zones: [DropZone]
    let zone: DropZone?
    let notchHeight: CGFloat

    var body: some View {
        HStack(spacing: zones.count > 2 ? Theme.Spacing.sm : Theme.Spacing.md) {
            ForEach(zones, id: \.self) { kind in
                DropZoneTile(kind: kind, current: zone, compact: zones.count > 2)
            }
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
    /// Three or four tiles: the glyph sits above a shorter label.
    let compact: Bool

    private var isActive: Bool { current == kind }
    private var isDimmed: Bool { current != nil && current != kind }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.innerCard, style: .continuous)
        let layout = compact ? AnyLayout(VStackLayout(spacing: Theme.Spacing.xs)) : AnyLayout(HStackLayout(spacing: Theme.Size.shelfPreviewGap))
        layout {
            Image(systemName: symbol)
                .font(Theme.Fonts.ui(Theme.Size.dropZoneGlyph))
            Text(compact ? shortLabel : label)
                .font(Theme.Fonts.ui(compact ? Theme.FontSize.small : Theme.FontSize.body, weight: isActive ? .semibold : .regular))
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
        case .zip: "Zip"
        case .toJPEG: "To JPEG"
        case .compressVideo: "Compress"
        }
    }

    private var shortLabel: String { kind == .keepOnShelf ? "Shelf" : label }

    private var symbol: String {
        switch kind {
        case .keepOnShelf: "tray.and.arrow.down"
        case .airDrop: "dot.radiowaves.up.forward"
        case .zip: "doc.zipper"
        case .toJPEG: "photo"
        case .compressVideo: "film"
        }
    }

    private var foreground: Color {
        kind == .airDrop ? Theme.Colors.airdropText : Theme.Colors.textPrimary
    }

    private var background: Color {
        kind == .airDrop ? (isActive ? Theme.Colors.airdropActiveBg : Theme.Colors.airdropBg)
            : (isActive ? Theme.Colors.dropZoneBgActive : Theme.Colors.dropZoneBg)
    }

    private var border: Color {
        kind == .airDrop ? (isActive ? Theme.Colors.airdropActiveBorder : Theme.Colors.airdropBorder)
            : (isActive ? Theme.Colors.dropZoneBorderActive : Theme.Colors.dropZoneBorder)
    }

    private var stroke: StrokeStyle {
        kind == .airDrop ? StrokeStyle(lineWidth: Theme.Size.shelfBorderWidth)
            : StrokeStyle(lineWidth: Theme.Size.shelfBorderWidth, dash: [Theme.Size.shelfDashLength, Theme.Size.shelfDashGap])
    }
}
