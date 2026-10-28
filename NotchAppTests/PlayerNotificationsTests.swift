import Foundation
import Testing
@testable import Notch

/// Spec: docs/DECISIONS.md "M3 media" — fallback tier maps Spotify's
/// `com.spotify.client.PlaybackStateChanged` and Music's `com.apple.Music.playerInfo`
/// distributed notifications to `NowPlaying` (no artwork).

private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

/// Captured from Spotify on the owner's Mac (2026-10-28 00:41:51 UTC, after pausing).
/// Values are NSNumbers, as in a real `Notification.userInfo`.
private func spotifyInfo(
    state: String = "Paused",
    position: Double? = 2.432,
    overrides: [AnyHashable: Any?] = [:]
) -> [AnyHashable: Any] {
    var info: [AnyHashable: Any] = [
        "Track Number": NSNumber(value: 7),
        "Disc Number": NSNumber(value: 1),
        "Play Count": NSNumber(value: 0),
        "Album": "THINK LATER",
        "Player State": state,
        "Has Artwork": NSNumber(value: 1),
        "Album Artist": "Tate McRae",
        "Duration": NSNumber(value: 159_401),
        "Popularity": NSNumber(value: 82),
        "Name": "exes",
        "Artist": "Tate McRae",
        "Track ID": "spotify:track:4E63weMCaNZuGPEFMnuEi8",
    ]
    if let position { info["Playback Position"] = NSNumber(value: position) }
    for (key, value) in overrides { info[key] = value }
    return info
}

@Suite("PlayerNotifications.nowPlaying(spotify:)")
struct SpotifyNotificationTests {

    @Test("Captured paused notification maps every field")
    func capturedPaused() {
        let np = PlayerNotifications.nowPlaying(spotify: spotifyInfo(), now: now)
        #expect(np == NowPlaying(
            bundleID: "com.spotify.client",
            title: "exes",
            artist: "Tate McRae",
            album: "THINK LATER",
            duration: 159.401,
            elapsed: 2.432,
            timestamp: now,
            isPlaying: false
        ))
        #expect(np?.source == .spotify)
        #expect(np?.artworkData == nil)
        #expect(np?.playbackRate == 1)
    }

    @Test("Player State → isPlaying / nil", arguments: [
        ("Playing", true as Bool?),
        ("Paused", false),
        ("Stopped", nil),
    ])
    func playerState(state: String, expected: Bool?) {
        #expect(PlayerNotifications.nowPlaying(spotify: spotifyInfo(state: state), now: now)?.isPlaying == expected)
    }

    @Test("Duration is milliseconds → seconds")
    func durationMilliseconds() {
        let info = spotifyInfo(overrides: ["Duration": NSNumber(value: 234_453)])
        #expect(PlayerNotifications.nowPlaying(spotify: info, now: now)?.duration == 234.453)
    }

    @Test("Playback Position (s) becomes elapsed, stamped with now")
    func positionStampedNow() throws {
        let np = try #require(PlayerNotifications.nowPlaying(spotify: spotifyInfo(state: "Playing", position: 2.686), now: now))
        #expect(np.elapsed == 2.686)
        #expect(np.timestamp == now)
        #expect(np.elapsed(at: now.addingTimeInterval(10)) == 12.686)
    }

    @Test("Integer position 0 (fresh track) is elapsed 0")
    func integerPosition() {
        let info = spotifyInfo(state: "Playing", overrides: ["Playback Position": NSNumber(value: 0)])
        #expect(PlayerNotifications.nowPlaying(spotify: info, now: now)?.elapsed == 0)
    }

    @Test("Plain Swift numbers bridge like NSNumbers")
    func swiftNumbers() {
        let info: [AnyHashable: Any] = ["Player State": "Playing", "Name": "exes", "Duration": 159_400, "Playback Position": 1.5]
        let np = PlayerNotifications.nowPlaying(spotify: info, now: now)
        #expect(np?.duration == 159.4)
        #expect(np?.elapsed == 1.5)
    }

    enum BadName: CaseIterable, Sendable {
        case empty, missing, notAString

        var value: Any? {
            switch self {
            case .empty: ""
            case .missing: nil
            case .notAString: NSNumber(value: 1)
            }
        }
    }

    @Test("Missing or empty Name → nil", arguments: BadName.allCases)
    func missingName(name: BadName) {
        #expect(PlayerNotifications.nowPlaying(spotify: spotifyInfo(overrides: ["Name": name.value]), now: now) == nil)
    }

    @Test("Missing Player State → nil")
    func missingState() {
        #expect(PlayerNotifications.nowPlaying(spotify: spotifyInfo(overrides: ["Player State": nil]), now: now) == nil)
    }

    @Test("Stopped notification with no track info → nil")
    func stoppedBare() {
        #expect(PlayerNotifications.nowPlaying(spotify: ["Player State": "Stopped"], now: now) == nil)
    }

    @Test("Only state and name: optional fields are nil")
    func minimal() {
        let np = PlayerNotifications.nowPlaying(spotify: ["Player State": "Playing", "Name": "exes"], now: now)
        #expect(np == NowPlaying(bundleID: "com.spotify.client", title: "exes", isPlaying: true))
    }

    @Test("Empty artist/album and zero duration become nil")
    func emptyOptionals() {
        let info = spotifyInfo(overrides: ["Artist": "", "Album": "", "Duration": NSNumber(value: 0)])
        let np = PlayerNotifications.nowPlaying(spotify: info, now: now)
        #expect(np?.artist == nil)
        #expect(np?.album == nil)
        #expect(np?.duration == nil)
        #expect(np?.progress(at: now) == nil)
    }
}

@Suite("PlayerNotifications.nowPlaying(music:)")
struct MusicNotificationTests {

    private func musicInfo(state: String = "Playing") -> [AnyHashable: Any] {
        [
            "Player State": state,
            "Name": "Runaway Baby",
            "Artist": "Bruno Mars",
            "Album": "Doo-Wops & Hooligans",
            "Total Time": NSNumber(value: 148_448),
            "Store URL": "itms://itunes.com/link?n=Runaway%20Baby",
        ]
    }

    @Test("Total Time (ms) → duration, no position → elapsed and timestamp nil")
    func mapsMusic() {
        let np = PlayerNotifications.nowPlaying(music: musicInfo(), now: now)
        #expect(np == NowPlaying(
            bundleID: "com.apple.Music",
            title: "Runaway Baby",
            artist: "Bruno Mars",
            album: "Doo-Wops & Hooligans",
            duration: 148.448,
            elapsed: nil,
            timestamp: nil,
            isPlaying: true
        ))
        #expect(np?.source == .appleMusic)
        #expect(np?.elapsed(at: now) == nil)
        #expect(np?.progress(at: now) == nil)
    }

    @Test("Player State → isPlaying / nil", arguments: [
        ("Playing", true as Bool?),
        ("Paused", false),
        ("Stopped", nil),
    ])
    func playerState(state: String, expected: Bool?) {
        #expect(PlayerNotifications.nowPlaying(music: musicInfo(state: state), now: now)?.isPlaying == expected)
    }

    @Test("Stopped with no track info → nil")
    func stoppedBare() {
        #expect(PlayerNotifications.nowPlaying(music: ["Player State": "Stopped"], now: now) == nil)
    }

    @Test("Missing Total Time → duration nil")
    func noTotalTime() {
        var info = musicInfo()
        info["Total Time"] = nil
        #expect(PlayerNotifications.nowPlaying(music: info, now: now)?.duration == nil)
    }
}

@Suite("Fallback position carry-forward")
struct CarryingPositionTests {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    private func music(_ title: String, playing: Bool, elapsed: TimeInterval? = nil, at timestamp: Date? = nil) -> NowPlaying {
        NowPlaying(bundleID: "com.apple.Music", title: title, artist: "A", album: "B", duration: 200,
                   elapsed: elapsed, timestamp: timestamp, isPlaying: playing)
    }

    @Test("Same track without a position keeps the previous one, interpolated to now")
    func sameTrack() {
        let previous = music("Song", playing: true, elapsed: 30, at: t0)
        let next = MediaController.carryingPosition(into: music("Song", playing: false), from: previous, now: t0.addingTimeInterval(10))
        #expect(next?.elapsed == 40)
        #expect(next?.timestamp == t0.addingTimeInterval(10))
        #expect(next?.isPlaying == false)
    }

    @Test("A paused previous state doesn't advance")
    func pausedPrevious() {
        let previous = music("Song", playing: false, elapsed: 30, at: t0)
        let next = MediaController.carryingPosition(into: music("Song", playing: true), from: previous, now: t0.addingTimeInterval(10))
        #expect(next?.elapsed == 30)
    }

    @Test("A new track starts at 0")
    func newTrack() {
        let previous = music("Old", playing: true, elapsed: 30, at: t0)
        let next = MediaController.carryingPosition(into: music("New", playing: true), from: previous, now: t0)
        #expect(next?.elapsed == 0)
        #expect(next?.timestamp == t0)
    }

    @Test("States that already have a position, and nil, pass through")
    func passThrough() {
        let withPosition = music("Song", playing: true, elapsed: 5, at: t0)
        #expect(MediaController.carryingPosition(into: withPosition, from: nil, now: t0.addingTimeInterval(99)) == withPosition)
        #expect(MediaController.carryingPosition(into: nil, from: withPosition, now: t0) == nil)
    }
}
