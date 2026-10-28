import Foundation

/// Fallback tier: Spotify and Music post distributed notifications on every state change.
/// No permission needed, no browsers, no artwork (fetched separately via AppleScript).
@MainActor
final class PlayerNotifications {
    nonisolated static let spotifyName = Notification.Name("com.spotify.client.PlaybackStateChanged")
    nonisolated static let musicName = Notification.Name("com.apple.Music.playerInfo")

    private var receiver: Receiver?

    /// `onChange(bundleID, nowPlaying)` — nowPlaying is nil when that player stopped.
    func start(onChange: @escaping @MainActor (String, NowPlaying?) -> Void) {
        stop()
        let receiver = Receiver(onChange: onChange)
        self.receiver = receiver
        let center = DistributedNotificationCenter.default()
        // .deliverImmediately: the default (coalesce) holds notifications while the app is
        // inactive, which it is whenever the user is working in another app.
        for name in [Self.spotifyName, Self.musicName] {
            center.addObserver(receiver, selector: #selector(Receiver.received(_:)), name: name,
                               object: nil, suspensionBehavior: .deliverImmediately)
        }
    }

    func stop() {
        if let receiver { DistributedNotificationCenter.default().removeObserver(receiver) }
        receiver = nil
    }

    private final class Receiver: NSObject {
        let onChange: @MainActor (String, NowPlaying?) -> Void

        init(onChange: @escaping @MainActor (String, NowPlaying?) -> Void) {
            self.onChange = onChange
        }

        // Distributed notifications are delivered on the main thread.
        @objc func received(_ note: Notification) {
            let info = note.userInfo ?? [:]
            let isSpotify = note.name == PlayerNotifications.spotifyName
            let state = isSpotify
                ? PlayerNotifications.nowPlaying(spotify: info, now: Date())
                : PlayerNotifications.nowPlaying(music: info, now: Date())
            let bundleID = isSpotify ? MediaSourceKind.spotifyBundleID : MediaSourceKind.musicBundleID
            let onChange = onChange
            MainActor.assumeIsolated { onChange(bundleID, state) }
        }
    }

    // MARK: Pure mapping (unit-tested)

    /// Spotify: "Player State", "Name", "Artist", "Album", "Duration" (ms), "Playback Position" (s).
    nonisolated static func nowPlaying(spotify info: [AnyHashable: Any], now: Date) -> NowPlaying? {
        nowPlaying(info, bundleID: MediaSourceKind.spotifyBundleID, durationScale: 1.0 / 1000, now: now)
    }

    /// Music: "Player State", "Name", "Artist", "Album", "Total Time" (ms); no position.
    nonisolated static func nowPlaying(music info: [AnyHashable: Any], now: Date) -> NowPlaying? {
        nowPlaying(info, bundleID: MediaSourceKind.musicBundleID, durationScale: 1.0 / 1000, now: now)
    }

    nonisolated private static func nowPlaying(_ info: [AnyHashable: Any], bundleID: String, durationScale: Double, now: Date) -> NowPlaying? {
        guard let state = info["Player State"] as? String, state != "Stopped",
              let title = info["Name"] as? String, !title.isEmpty else { return nil }
        let duration = ((info["Duration"] ?? info["Total Time"]) as? NSNumber).map { $0.doubleValue * durationScale }
        let position = (info["Playback Position"] as? NSNumber)?.doubleValue
        return NowPlaying(
            bundleID: bundleID,
            title: title,
            artist: (info["Artist"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            album: (info["Album"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            duration: duration.flatMap { $0 > 0 ? $0 : nil },
            elapsed: position,
            timestamp: position == nil ? nil : now,
            isPlaying: state == "Playing"
        )
    }
}
