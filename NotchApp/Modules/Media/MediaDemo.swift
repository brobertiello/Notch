#if DEBUG
import AppKit

/// Sample tracks for capturing the panel (`scripts/notch-debug.swift media:demo`), so a
/// screenshot shows music without playing anything. Debug builds only.
enum MediaDemo {
    /// Oldest first; the last is the one playing. They report a browser as their player, which
    /// Notch shows but never scripts.
    static func tracks(now: Date) -> [NowPlaying] {
        let samples: [(title: String, artist: String, album: String, duration: TimeInterval, colors: (NSColor, NSColor))] = [
            ("Slow Orbit", "Halden", "Apogee", 201, (.systemTeal, .systemBlue)),
            ("Second Wind", "Northfield", "Field Notes", 188, (.systemOrange, .systemPink)),
            ("Glass Hours", "Mira Sol", "Glass Hours", 242, (.systemPurple, .systemIndigo)),
            ("Paper Lanterns", "June & the Tides", "Evenings", 216, (.systemYellow, .systemOrange)),
            ("Low Tide", "Harbor Lights", "Shorelines", 227, (.systemIndigo, .systemPink)),
        ]
        return samples.enumerated().map { index, sample in
            let isCurrent = index == samples.count - 1
            return NowPlaying(bundleID: "com.apple.Safari", title: sample.title, artist: sample.artist, album: sample.album,
                              duration: sample.duration, elapsed: isCurrent ? 84 : 0, timestamp: now,
                              isPlaying: isCurrent, artworkData: artwork(sample.colors.0, sample.colors.1))
        }
    }

    /// A diagonal two-color square, as PNG data.
    private static func artwork(_ first: NSColor, _ second: NSColor) -> Data? {
        let side = 300
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSGradient(starting: first, ending: second)?.draw(in: NSRect(x: 0, y: 0, width: side, height: side), angle: 45)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
#endif
