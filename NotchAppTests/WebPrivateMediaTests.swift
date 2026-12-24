import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 Web — private tabs leave no trace. Media playing in one still gets media
/// keys and the notch's controls, but its title, artist, site and artwork never reach macOS
/// Now Playing (visible system-wide) or Notch's own Recently played file.

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func media(title: String? = "Episode 4", artist: String? = "Channel",
                   artwork: String? = "https://example.com/a.jpg") throws -> WebMediaState {
    var body: [String: Any] = ["state": "playing", "time": 12, "duration": 60, "rate": 1, "muted": false, "video": true, "pip": false]
    body["title"] = title
    body["artist"] = artist
    body["artwork"] = artwork
    return try #require(WebMediaState(message: body, now: t0))
}

@MainActor
@Suite("Private tabs and Now Playing")
struct WebPrivateMediaTests {
    // MARK: - What is published to macOS Now Playing

    @Test("An ordinary tab publishes the page's title and artist")
    func ordinaryTab() throws {
        let item = WebNowPlaying.Item(media: try media(), tabTitle: "Video – Example", site: "example.com", isPrivate: false)
        #expect(item.title == "Episode 4")
        #expect(item.artist == "Channel")
    }

    @Test("Without Media Session metadata an ordinary tab falls back to the tab title and site")
    func ordinaryTabFallbacks() throws {
        let item = WebNowPlaying.Item(media: try media(title: nil, artist: nil), tabTitle: "Video – Example",
                                      site: "example.com", isPrivate: false)
        #expect(item.title == "Video – Example")
        #expect(item.artist == "example.com")
        #expect(WebNowPlaying.Item(media: try media(title: nil, artist: nil), tabTitle: "Video", site: nil, isPrivate: false).artist == "Web")
    }

    @Test("A private tab publishes no title, artist, site or artwork")
    func privateTabIsRedacted() throws {
        let item = WebNowPlaying.Item(media: try media(), tabTitle: "Video – Example", site: "example.com", isPrivate: true)
        #expect(item.title == "Private Tab")
        #expect(item.artist == "Web")
        #expect(item.state.title == nil)
        #expect(item.state.artist == nil)
        #expect(item.state.artworkURL == nil)
    }

    @Test("A private tab keeps what the transport controls need")
    func privateTabKeepsPlaybackState() throws {
        let item = WebNowPlaying.Item(media: try media(), tabTitle: "Video – Example", site: "example.com", isPrivate: true)
        #expect(item.state.isPlaying)
        #expect(item.state.time == 12)
        #expect(item.state.duration == 60)
        #expect(item.state.hasVideo)
    }

    // MARK: - What the Media module is told

    @Test("In-app playback from a private tab carries no site and is marked private")
    func privateInAppState() throws {
        let state = InAppPlayback.State(media: try media(), site: "example.com", isPrivate: true)
        #expect(state.isPrivate)
        #expect(state.site == nil)
        #expect(state.isPlaying)
    }

    @Test("In-app playback from an ordinary tab carries its site")
    func ordinaryInAppState() throws {
        let state = InAppPlayback.State(media: try media(), site: "example.com", isPrivate: false)
        #expect(!state.isPrivate)
        #expect(state.site == "example.com")
    }

    // MARK: - Recently played

    private func nowPlaying(bundleID: String) -> NowPlaying {
        NowPlaying(bundleID: bundleID, title: "Private Tab", isPlaying: true)
    }

    private var ownBundleID: String { Bundle.main.bundleIdentifier ?? "com.brobertiello.notch" }

    @Test("Playback from a private tab is never written to Recently played")
    func privatePlaybackIsNotRecorded() {
        let inApp = InAppPlayback.State(isPlaying: true, isPrivate: true)
        #expect(!MediaHistory.records(nowPlaying(bundleID: ownBundleID), inApp: inApp))
    }

    @Test("Ordinary web playback is recorded")
    func ordinaryPlaybackIsRecorded() {
        let inApp = InAppPlayback.State(isPlaying: true, isPrivate: false)
        #expect(MediaHistory.records(nowPlaying(bundleID: ownBundleID), inApp: inApp))
    }

    @Test("Another player is recorded even while a private tab has paused media")
    func otherPlayersAreRecorded() {
        let inApp = InAppPlayback.State(isPlaying: false, isPrivate: true)
        #expect(MediaHistory.records(nowPlaying(bundleID: MediaSourceKind.spotifyBundleID), inApp: inApp))
        #expect(MediaHistory.records(nowPlaying(bundleID: MediaSourceKind.spotifyBundleID), inApp: nil))
    }
}
