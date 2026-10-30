import CoreGraphics

/// Where everything sits on the Media page, compact (C, the default) or with the large artwork
/// (D). The page animates between the two sets of frames. Pure — tested.
///
/// Compact: a player card on top — art, then the title with the controls to its right over a
/// shorter progress bar, and the waveform with the player / output / volume row in the right
/// column; things line up with the art's top and bottom — and Recently played tiles below.
/// Large: the art fills a card of its own; the details card stacks title and controls, progress,
/// waveform, a scrolling Recently played list and the output row.
struct MediaLayout: Equatable {
    var card1: CGRect
    var card2: CGRect
    var art: CGRect
    var title: CGRect
    var transport: CGRect
    var progress: CGRect
    var wave: CGRect
    var controls: CGRect
    /// Compact only: the Recently played header and tiles. Large only: the list.
    var recentHeader: CGRect
    var recentTiles: CGRect
    var recentList: CGRect

    static let pad: CGFloat = 16
    static let gap: CGFloat = 12
    static let transportWidth: CGFloat = 136
    static let titleHeight: CGFloat = 44
    static let progressHeight: CGFloat = 22
    static let headerHeight: CGFloat = 18
    static let listRowGap: CGFloat = 9

    static func compact(in size: CGSize) -> MediaLayout {
        let w = size.width, h = size.height
        let art = CGRect(x: pad, y: pad, width: Theme.Size.mediaArtCompact, height: Theme.Size.mediaArtCompact)
        let card1 = CGRect(x: 0, y: 0, width: w, height: Theme.Size.mediaCompactPlayerHeight)
        let card2 = CGRect(x: 0, y: card1.maxY + gap, width: w, height: h - card1.maxY - gap)
        let textX = art.maxX + pad
        // The right column (waveform over the output row) takes about a third.
        let columnWidth = (w - textX - pad) * 0.42
        let columnX = w - pad - columnWidth
        let progressWidth = columnX - gap * 1.5 - textX
        let progress = CGRect(x: textX, y: art.maxY - progressHeight, width: progressWidth, height: progressHeight)
        let transport = CGRect(x: progress.maxX - transportWidth, y: art.minY + 27, width: transportWidth,
                               height: Theme.Size.mediaPlayCompact)
        let title = CGRect(x: textX, y: transport.minY - 1, width: transport.minX - textX - gap, height: titleHeight)
        let controls = CGRect(x: columnX, y: art.maxY - Theme.Size.mediaControlsHeight, width: columnWidth,
                              height: Theme.Size.mediaControlsHeight)
        let waveInset = columnWidth * 0.085
        let wave = CGRect(x: columnX + waveInset, y: art.minY + 8, width: columnWidth - waveInset * 2, height: 60)
        let header = CGRect(x: pad, y: card2.minY + pad, width: w / 3, height: headerHeight)
        let tiles = CGRect(x: pad, y: header.maxY + gap, width: w - pad * 2, height: card2.maxY - header.maxY - gap - pad)
        return MediaLayout(card1: card1, card2: card2, art: art, title: title, transport: transport, progress: progress,
                           wave: wave, controls: controls, recentHeader: header, recentTiles: tiles,
                           recentList: CGRect(x: w - Theme.Size.mediaLargeArtColumn, y: card2.minY + pad, width: 1, height: 1))
    }

    static func large(in size: CGSize) -> MediaLayout {
        let w = size.width, h = size.height
        let column = Theme.Size.mediaLargeArtColumn
        let card1 = CGRect(x: 0, y: 0, width: column, height: h)
        let card2 = CGRect(x: column + gap, y: 0, width: w - column - gap, height: h)
        let side = column - pad * 2
        let art = CGRect(x: pad, y: (h - side) / 2, width: side, height: side)
        let x = card2.minX + 18, width = card2.width - 36
        let transport = CGRect(x: x + width - transportWidth, y: 18, width: transportWidth, height: Theme.Size.mediaPlayCompact)
        let title = CGRect(x: x, y: 18, width: transport.minX - x - gap, height: titleHeight)
        let progress = CGRect(x: x, y: 72, width: width, height: progressHeight)
        let waveInset = width * 0.08
        let wave = CGRect(x: x + waveInset, y: progress.maxY + 18, width: width - waveInset * 2, height: 18)
        let controls = CGRect(x: x, y: h - pad - Theme.Size.mediaControlsHeight - 4, width: width, height: Theme.Size.mediaControlsHeight)
        // The list sits midway between the waveform and the output row.
        let rows = Theme.Size.mediaRecentRowsVisible
        let listHeight = headerHeight + listRowGap + rows * Theme.Size.mediaRecentRowArt + (rows - 1) * listRowGap
        let free = controls.minY - wave.maxY - listHeight
        let list = CGRect(x: x, y: wave.maxY + free / 2, width: width, height: listHeight)
        return MediaLayout(card1: card1, card2: card2, art: art, title: title, transport: transport, progress: progress,
                           wave: wave, controls: controls,
                           recentHeader: CGRect(x: x, y: list.minY, width: width / 2, height: headerHeight),
                           recentTiles: CGRect(x: x, y: list.minY + headerHeight + gap, width: width, height: list.height - headerHeight - gap),
                           recentList: list)
    }
}
