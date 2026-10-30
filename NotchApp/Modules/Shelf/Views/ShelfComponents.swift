import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// File categories for the type-badge colors (`color.fileBadge.*`).
enum ShelfFileKind {
    case image, document, archive, audio, video, code, folder, other

    init(_ item: ShelfItem) {
        guard !item.isDirectory else { self = .folder; return }
        guard let type = item.contentType else { self = .other; return }
        if type.conforms(to: .image) { self = .image }
        else if type.conforms(to: .movie) || type.conforms(to: .video) { self = .video }
        else if type.conforms(to: .audio) { self = .audio }
        else if type.conforms(to: .archive) || type.conforms(to: .diskImage) { self = .archive }
        else if type.conforms(to: .sourceCode) || type.conforms(to: .script) || type.conforms(to: .json)
            || type.conforms(to: .xml) || type.conforms(to: .propertyList) { self = .code }
        else if type.conforms(to: .pdf) || type.conforms(to: .text) || type.conforms(to: .presentation)
            || type.conforms(to: .spreadsheet) || type.conforms(to: .compositeContent) { self = .document }
        else { self = .other }
    }

    var color: Color {
        switch self {
        case .image: Theme.Colors.fileBadgeImage
        case .document: Theme.Colors.fileBadgeDocument
        case .archive: Theme.Colors.fileBadgeArchive
        case .audio: Theme.Colors.fileBadgeAudio
        case .video: Theme.Colors.fileBadgeVideo
        case .code: Theme.Colors.fileBadgeCode
        case .folder: Theme.Colors.fileBadgeFolder
        case .other: Theme.Colors.fileBadgeOther
        }
    }
}

/// Strings shared by the Shelf page and Home card.
enum ShelfText {
    /// "1 item", "5 items".
    static func count(_ count: Int) -> String {
        count == 1 ? "1 item" : "\(count) items"
    }

    /// "1 day", "12 hours", "30 minutes" — the largest whole unit of the shelf lifetime.
    static func lifetime(_ interval: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.unitsStyle = .full
        formatter.maximumUnitCount = 1
        return formatter.string(from: interval) ?? ""
    }
}

/// Drag-out and open for the shelf's copy of a file.
@MainActor
enum ShelfFileActions {
    /// Files carry their own type plus `public.file-url` (Mail attaches, Finder copies);
    /// folders only the file URL, since a folder has no file representation to hand over.
    static func dragProvider(for item: ShelfItem, store: ShelfStore) -> NSItemProvider {
        let url = store.fileURL(for: item)
        let provider = item.isDirectory
            ? NSItemProvider(object: url as NSURL)
            : NSItemProvider(contentsOf: url) ?? NSItemProvider(object: url as NSURL)
        provider.suggestedName = item.fileName
        return provider
    }

    static func open(_ item: ShelfItem, store: ShelfStore) {
        NSWorkspace.shared.open(store.fileURL(for: item))
    }

    /// Space: Quick Look in its own window (the panel never takes the keyboard, so the preview
    /// runs as qlmanage's); Space again closes it.
    static func toggleQuickLook(_ item: ShelfItem, store: ShelfStore) {
        if let running = quickLook, running.isRunning {
            running.terminate()
            quickLook = nil
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/qlmanage")
        process.arguments = ["-p", store.fileURL(for: item).path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        quickLook = process
    }

    private static var quickLook: Process?
}

/// Moves a focus index through a grid of `count` items, `columns` wide. Pure — tested.
enum GridFocus {
    static func move(_ index: Int?, count: Int, columns: Int, command: PageCommand) -> Int? {
        guard count > 0 else { return nil }
        guard let index else { return 0 }
        let next: Int = switch command {
        case .moveLeft: index - 1
        case .moveRight: index + 1
        case .moveUp: index - columns
        case .moveDown: index + columns
        default: index
        }
        return min(max(next, 0), count - 1)
    }
}

/// QuickLook thumbnail when the store has one, otherwise the colored type badge. Fills its
/// frame and asks the store for a thumbnail at its pixel size when it first appears.
struct ShelfPreview: View {
    let item: ShelfItem
    let store: ShelfStore
    let cornerRadius: CGFloat
    var badgeSize = Theme.FontSize.caption

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { proxy in
            content
                .frame(width: proxy.size.width, height: proxy.size.height)
                .onAppear { requestThumbnail(size: proxy.size) }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
    }

    @ViewBuilder private var content: some View {
        if let thumbnail = store.thumbnails[item.id] {
            Image(nsImage: thumbnail)
                .resizable()
                .scaledToFit()
                .padding(Theme.Spacing.xs)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.Colors.surfaceRaised)
        } else {
            Text(item.badge)
                .font(Theme.Fonts.mono(badgeSize))
                .foregroundStyle(Theme.Colors.fileBadgeText)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, Theme.Spacing.xs)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ShelfFileKind(item).color)
        }
    }

    private func requestThumbnail(size: CGSize) {
        guard store.thumbnails[item.id] == nil, size.width > 0, size.height > 0 else { return }
        store.requestThumbnail(for: item, size: CGSize(width: size.width * displayScale,
                                                       height: size.height * displayScale))
    }
}

/// The 1.5 pt dashed outline of the shelf drop area (page section and Home card).
struct ShelfDashedBorder: View {
    var cornerRadius = Theme.Radius.card
    var color = Theme.Colors.dashedBorder

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(color, style: StrokeStyle(lineWidth: Theme.Size.shelfBorderWidth,
                                                    dash: [Theme.Size.shelfDashLength, Theme.Size.shelfDashGap]))
            .accessibilityHidden(true)
    }
}

/// Rounded-rect action button (Shelf page row, Home card). Disabled = quaternary text.
struct ShelfButtonStyle: ButtonStyle {
    var background = Theme.Colors.chip
    var foreground = Theme.Colors.textPrimary
    var font = Theme.Fonts.body
    var paddingV = Theme.Size.shelfButtonPaddingV
    var paddingH = Theme.Spacing.xl
    var fillsWidth = false

    func makeBody(configuration: Configuration) -> some View {
        ShelfButtonBody(configuration: configuration, style: self)
    }
}

private struct ShelfButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let style: ShelfButtonStyle
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(style.font)
            .foregroundStyle(isEnabled ? style.foreground : Theme.Colors.textQuaternary)
            .lineLimit(1)
            .padding(.vertical, style.paddingV)
            .padding(.horizontal, style.paddingH)
            .frame(maxWidth: style.fillsWidth ? .infinity : nil, minHeight: Theme.Size.minTouchTarget)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(style.background))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
    }
}

/// "AirDrop all" label: AirDrop glyph + text.
struct ShelfAirDropLabel: View {
    var body: some View {
        HStack(spacing: Theme.Size.shelfPreviewGap) {
            Image(systemName: "dot.radiowaves.up.forward")
                .accessibilityHidden(true)
            Text("AirDrop all")
        }
    }
}
