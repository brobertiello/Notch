import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 (Media page: source chip, progress bar, m:ss times), docs/DECISIONS.md "M3 media".

private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

private func track(
    bundleID: String = MediaSourceKind.spotifyBundleID,
    title: String = "NOKIA",
    artist: String? = "Drake",
    album: String? = "$ome $exy $ongs 4 U",
    duration: TimeInterval? = 241.023,
    elapsed: TimeInterval? = 10,
    timestamp: Date? = t0,
    playbackRate: Double = 1,
    isPlaying: Bool = true
) -> NowPlaying {
    NowPlaying(
        bundleID: bundleID,
        title: title,
        artist: artist,
        album: album,
        duration: duration,
        elapsed: elapsed,
        timestamp: timestamp,
        playbackRate: playbackRate,
        isPlaying: isPlaying
    )
}

// MARK: - Elapsed / progress

@Suite("NowPlaying elapsed and progress")
struct NowPlayingElapsedTests {

    @Test("Playing interpolates elapsed by wall time × rate", arguments: [
        (rate: 1.0, after: 5.0, expected: 15.0),
        (rate: 2.0, after: 5.0, expected: 20.0),
        (rate: 0.5, after: 4.0, expected: 12.0),
        (rate: 1.0, after: 0.0, expected: 10.0),
    ])
    func interpolatesWhilePlaying(rate: Double, after: TimeInterval, expected: TimeInterval) {
        let np = track(playbackRate: rate)
        #expect(np.elapsed(at: t0.addingTimeInterval(after)) == expected)
    }

    @Test("Paused elapsed is frozen at the reported value", arguments: [0.0, 5, 3600])
    func frozenWhilePaused(after: TimeInterval) {
        let np = track(isPlaying: false)
        #expect(np.elapsed(at: t0.addingTimeInterval(after)) == 10)
    }

    @Test("A date before the timestamp never moves elapsed backwards")
    func dateBeforeTimestamp() {
        #expect(track().elapsed(at: t0.addingTimeInterval(-5)) == 10)
    }

    @Test("Playing without a timestamp returns the reported elapsed")
    func playingWithoutTimestamp() {
        #expect(track(timestamp: nil).elapsed(at: t0.addingTimeInterval(30)) == 10)
    }

    @Test("Elapsed is clamped to the duration")
    func clampedToDuration() {
        let np = track(duration: 180, elapsed: 170)
        #expect(np.elapsed(at: t0.addingTimeInterval(30)) == 180)
        #expect(np.progress(at: t0.addingTimeInterval(30)) == 1)
    }

    @Test("Elapsed is clamped to 0 from below")
    func clampedToZero() {
        #expect(track(elapsed: -3, isPlaying: false).elapsed(at: t0) == 0)
        #expect(track(elapsed: -3).elapsed(at: t0.addingTimeInterval(1)) == 0)
    }

    @Test("Without a duration elapsed is unbounded")
    func noDurationNoClamp() {
        #expect(track(duration: nil, elapsed: 1000).elapsed(at: t0.addingTimeInterval(500)) == 1500)
    }

    @Test("No elapsed → elapsed and progress are nil")
    func nilWithoutElapsed() {
        let np = track(elapsed: nil)
        #expect(np.elapsed(at: t0.addingTimeInterval(5)) == nil)
        #expect(np.progress(at: t0.addingTimeInterval(5)) == nil)
    }

    @Test("Progress is nil without a usable duration", arguments: [nil, 0.0, -1.0])
    func progressNilWithoutDuration(duration: TimeInterval?) {
        #expect(track(duration: duration).progress(at: t0) == nil)
    }

    @Test("Progress is elapsed / duration")
    func progressFraction() {
        let np = track(duration: 200, elapsed: 50)
        #expect(np.progress(at: t0) == 0.25)
        #expect(np.progress(at: t0.addingTimeInterval(50)) == 0.5)
        #expect(track(duration: 200, elapsed: 50, isPlaying: false).progress(at: t0.addingTimeInterval(50)) == 0.25)
    }
}

// MARK: - trackKey

@Suite("NowPlaying.trackKey")
struct NowPlayingTrackKeyTests {

    enum Change: String, CaseIterable, Sendable {
        case title, artist, album, bundleID, artistRemoved
        case elapsed, timestamp, isPlaying, duration, playbackRate, artwork

        var changesTrack: Bool {
            switch self {
            case .title, .artist, .album, .bundleID, .artistRemoved: true
            case .elapsed, .timestamp, .isPlaying, .duration, .playbackRate, .artwork: false
            }
        }

        func apply(to np: inout NowPlaying) {
            switch self {
            case .title: np.title = "Hotline Bling"
            case .artist: np.artist = "Rihanna"
            case .album: np.album = "Views"
            case .bundleID: np.bundleID = MediaSourceKind.musicBundleID
            case .artistRemoved: np.artist = nil
            case .elapsed: np.elapsed = 99
            case .timestamp: np.timestamp = t0.addingTimeInterval(42)
            case .isPlaying: np.isPlaying.toggle()
            case .duration: np.duration = 1
            case .playbackRate: np.playbackRate = 2
            case .artwork: np.artworkData = Data([1, 2, 3])
            }
        }
    }

    @Test("trackKey changes only when the track identity changes", arguments: Change.allCases)
    func keyChanges(change: Change) {
        let before = track()
        var after = before
        change.apply(to: &after)
        #expect((after.trackKey != before.trackKey) == change.changesTrack)
    }

    @Test("Same identity fields → same key")
    func stableKey() {
        #expect(track(elapsed: 0).trackKey == track(elapsed: 120, isPlaying: false).trackKey)
    }
}

// MARK: - MediaSourceKind

@Suite("MediaSourceKind")
struct MediaSourceKindTests {

    @Test("Bundle ID → source chip", arguments: [
        ("com.spotify.client", nil, MediaSourceKind.spotify),
        ("com.apple.Music", nil, .appleMusic),
        ("com.google.Chrome", nil, .browser),
        ("com.apple.Safari", nil, .browser),
        ("company.thebrowser.Browser", nil, .browser), // Arc
        ("org.mozilla.firefox", nil, .browser),
        // Browser media reported by a helper process, with the browser as parent.
        ("com.google.Chrome.helper", "com.google.Chrome", .browser),
        ("com.apple.WebKit.GPU", "com.apple.Safari", .browser),
        ("com.example.helper", "com.spotify.client", .spotify),
    ] as [(String, String?, MediaSourceKind)])
    func known(bundleID: String, parent: String?, expected: MediaSourceKind) {
        #expect(MediaSourceKind(bundleID: bundleID, parentBundleID: parent) == expected)
    }

    @Test("Unknown players have no source chip", arguments: [
        ("com.example.player", nil),
        ("com.example.helper", "com.example.app"),
        ("", nil),
        ("com.spotify.client.helper", nil), // prefix of a known ID is not a match
    ] as [(String, String?)])
    func unknown(bundleID: String, parent: String?) {
        #expect(MediaSourceKind(bundleID: bundleID, parentBundleID: parent) == nil)
    }

    @Test("NowPlaying.source uses bundle and parent IDs")
    func nowPlayingSource() {
        var np = track()
        #expect(np.source == .spotify)
        np.bundleID = "com.google.Chrome.helper"
        #expect(np.source == nil)
        np.parentBundleID = "com.google.Chrome"
        #expect(np.source == .browser)
    }

    @Test("Display names")
    func displayNames() {
        #expect(MediaSourceKind.allCases.map(\.displayName) == ["Spotify", "Apple Music", "Browser", "Web"])
    }
}

// MARK: - MediaTimeFormat

@Suite("MediaTimeFormat")
struct MediaTimeFormatTests {

    @Test("Seconds → m:ss or h:mm:ss", arguments: [
        (0, "0:00"),
        (5, "0:05"),
        (59, "0:59"),
        (60, "1:00"),
        (61, "1:01"),
        (234.453, "3:54"),
        (3599, "59:59"),
        (3600, "1:00:00"),
        (3661, "1:01:01"),
        (36_000 + 59 * 60 + 59, "10:59:59"),
    ] as [(TimeInterval, String)])
    func formats(seconds: TimeInterval, expected: String) {
        #expect(MediaTimeFormat.string(seconds) == expected)
    }

    @Test("Fractions round down", arguments: [
        (59.999, "0:59"),
        (0.9, "0:00"),
        (3599.99, "59:59"),
    ] as [(TimeInterval, String)])
    func roundsDown(seconds: TimeInterval, expected: String) {
        #expect(MediaTimeFormat.string(seconds) == expected)
    }

    @Test("Negative → 0:00", arguments: [-0.5, -1, -3600])
    func negative(seconds: TimeInterval) {
        #expect(MediaTimeFormat.string(seconds) == "0:00")
    }

    @Test("Non-finite input doesn't trap", arguments: [TimeInterval.nan, .infinity, -.infinity])
    func nonFinite(seconds: TimeInterval) {
        #expect(MediaTimeFormat.string(seconds) == "0:00")
    }

    @Test("Huge input is capped instead of trapping")
    func huge() {
        #expect(MediaTimeFormat.string(1e19) == "99:59:59")
    }
}
