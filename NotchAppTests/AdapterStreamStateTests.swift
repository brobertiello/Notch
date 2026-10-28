import Foundation
import Testing
@testable import Notch

/// Spec: docs/DECISIONS.md "M3 media" — the app parses mediaremote-adapter `stream --micros`
/// JSON lines: a full payload on track change, small diffs on pause/play, `null` removes a key,
/// and bursts of `contentItemIdentifier`-only diffs that must not change what's shown.
///
/// Fixtures are lines captured from Spotify on the owner's Mac (macOS 26.6, adapter `0e82bf1`),
/// kept verbatim apart from shortening.

private func data(_ string: String) -> Data { Data(string.utf8) }
private func micros(_ value: Double) -> Date { Date(timeIntervalSince1970: value / 1_000_000) }

// MARK: - Captured `stream --micros` session

private enum Captured {
    static let empty = #"{"type":"data","diff":false,"payload":{}}"#
    static let heyBaby = #"{"type":"data","diff":false,"payload":{"playbackRate":1,"timestampEpochMicros":1793148397504307,"album":"Planet Pit (Deluxe Version)","mediaType":"kMRMediaRemoteNowPlayingInfoTypeAudio","trackNumber":4,"elapsedTimeMicros":0,"playing":true,"bundleIdentifier":"com.spotify.client","processIdentifier":26058,"title":"Hey Baby (Drop It to the Floor) (feat. T-Pain)","totalDiscCount":0,"totalTrackCount":0,"durationMicros":234453000,"artist":"Pitbull","contentItemIdentifier":"AE70B3A4-07C7-4AEE-8839-87A4DE56069D"}}"#
    static let pause = #"{"type":"data","diff":true,"payload":{"playing":false}}"#
    static let play = #"{"type":"data","diff":true,"payload":{"playing":true}}"#
    static let rateNull = #"{"type":"data","diff":true,"payload":{"elapsedTimeMicros":64331999,"playbackRate":null,"timestampEpochMicros":1793148463301461,"contentItemIdentifier":"D4CDE1DF-38B2-499A-8263-705A43702917"}}"#
    static let rateOne = #"{"type":"data","diff":true,"payload":{"elapsedTimeMicros":64578000,"playbackRate":1,"timestampEpochMicros":1793148463910718,"contentItemIdentifier":"9DBAC923-26C5-4B5F-B191-50D020E2610A"}}"#
    static let nokia = #"{"type":"data","diff":false,"payload":{"playbackRate":1,"timestampEpochMicros":1793148464688529,"album":"$ome $exy $ongs 4 U","mediaType":"kMRMediaRemoteNowPlayingInfoTypeAudio","trackNumber":14,"elapsedTimeMicros":0,"playing":true,"bundleIdentifier":"com.spotify.client","processIdentifier":26058,"title":"NOKIA","totalDiscCount":0,"totalTrackCount":0,"durationMicros":241023000,"artist":"Drake","contentItemIdentifier":"7EC7F475-978E-45FC-9D2D-253E8D93DAE1"}}"#
    static let noise = #"{"type":"data","diff":true,"payload":{"timestampEpochMicros":1793148465454637,"contentItemIdentifier":"1AF5FEFC-23CD-469D-81C9-27A31D639FB3"}}"#
    static let noiseIDOnly = #"{"type":"data","diff":true,"payload":{"contentItemIdentifier":"077EF055-BAA1-4D87-9E68-76F982A0FF8F"}}"#

    /// `get --micros` output, same track as `heyBaby`.
    static let get = #"{"playbackRate":1,"timestampEpochMicros":1793148397504307,"album":"Planet Pit (Deluxe Version)","mediaType":"kMRMediaRemoteNowPlayingInfoTypeAudio","trackNumber":4,"elapsedTimeMicros":0,"playing":true,"bundleIdentifier":"com.spotify.client","processIdentifier":26058,"title":"Hey Baby (Drop It to the Floor) (feat. T-Pain)","totalDiscCount":0,"totalTrackCount":0,"durationMicros":234453000,"artist":"Pitbull","contentItemIdentifier":"AE70B3A4-07C7-4AEE-8839-87A4DE56069D"}"#

    static let heyBabyNowPlaying = NowPlaying(
        bundleID: "com.spotify.client",
        title: "Hey Baby (Drop It to the Floor) (feat. T-Pain)",
        artist: "Pitbull",
        album: "Planet Pit (Deluxe Version)",
        duration: 234.453,
        elapsed: 0,
        timestamp: micros(1_793_148_397_504_307),
        playbackRate: 1,
        isPlaying: true
    )

    static let nokiaNowPlaying = NowPlaying(
        bundleID: "com.spotify.client",
        title: "NOKIA",
        artist: "Drake",
        album: "$ome $exy $ongs 4 U",
        duration: 241.023,
        elapsed: 0,
        timestamp: micros(1_793_148_464_688_529),
        playbackRate: 1,
        isPlaying: true
    )
}

/// Older capture without `--micros`: seconds as doubles and ISO 8601 timestamps.
private enum CapturedSeconds {
    static let runawayBaby = #"{"type":"data","diff":false,"payload":{"playbackRate":1,"album":"Doo-Wops & Hooligans","mediaType":"kMRMediaRemoteNowPlayingInfoTypeAudio","trackNumber":4,"elapsedTime":0.126,"timestamp":"2026-10-28T00:41:27Z","bundleIdentifier":"com.spotify.client","processIdentifier":26058,"title":"Runaway Baby","totalDiscCount":0,"totalTrackCount":0,"duration":148.44800000000001,"artist":"Bruno Mars","contentItemIdentifier":"58FF7AC7-A364-40C6-83DE-5FF9F7482453","playing":true}}"#
    static let exes = #"{"type":"data","diff":false,"payload":{"playbackRate":1,"album":"THINK LATER","mediaType":"kMRMediaRemoteNowPlayingInfoTypeAudio","trackNumber":7,"elapsedTime":0,"timestamp":"2026-10-28T00:41:48Z","bundleIdentifier":"com.spotify.client","processIdentifier":26058,"title":"exes","totalDiscCount":0,"totalTrackCount":0,"duration":159.40000000000001,"artist":"Tate McRae","contentItemIdentifier":"61D9FBD4-7D91-44F8-8C04-C55BAEB45B45","playing":true}}"#
    static let pause = #"{"type":"data","diff":true,"payload":{"playing":false}}"#
    static let pausedPosition = #"{"type":"data","diff":true,"payload":{"playbackRate":null,"elapsedTime":2.4319999999999999,"timestamp":"2026-10-28T00:41:52Z","contentItemIdentifier":"39F51386-2E9D-414E-AADC-780E0E525542","duration":159.40100000000001}}"#

    // 2026-10-28T00:41:27Z / 00:41:48Z / 00:41:52Z
    static let t27 = Date(timeIntervalSince1970: 1_793_148_087)
    static let t48 = Date(timeIntervalSince1970: 1_793_148_108)
    static let t52 = Date(timeIntervalSince1970: 1_793_148_112)
}

// MARK: - Replay

@Suite("AdapterStreamState: captured stream replay")
struct AdapterStreamReplayTests {

    @Test("Replaying the captured --micros session step by step")
    func replayMicros() throws {
        var state = AdapterStreamState()

        // Adapter starts with an empty full payload when nothing is known yet.
        #expect(try state.apply(line: data(Captured.empty)) == nil)
        #expect(state.fields.isEmpty)

        // Full payload.
        var expected = Captured.heyBabyNowPlaying
        #expect(try state.apply(line: data(Captured.heyBaby)) == expected)
        #expect(state.nowPlaying == expected)

        // Pause diff flips only isPlaying.
        expected.isPlaying = false
        #expect(try state.apply(line: data(Captured.pause)) == expected)

        // Play diff flips it back.
        expected.isPlaying = true
        #expect(try state.apply(line: data(Captured.play)) == expected)

        // playbackRate: null removes the key; the rate stays 1; elapsed/timestamp from micros.
        expected.elapsed = 64.331999
        expected.timestamp = micros(1_793_148_463_301_461)
        let afterRateNull = try state.apply(line: data(Captured.rateNull))
        #expect(afterRateNull == expected)
        #expect(afterRateNull?.playbackRate == 1)
        #expect(state.fields["playbackRate"] == nil)
        #expect(state.fields["title"] as? String == expected.title)

        // Rate back to 1.
        expected.elapsed = 64.578
        expected.timestamp = micros(1_793_148_463_910_718)
        #expect(try state.apply(line: data(Captured.rateOne)) == expected)
        #expect(state.fields["playbackRate"] != nil)

        // Track change: full payload replaces everything.
        let afterSkip = try state.apply(line: data(Captured.nokia))
        #expect(afterSkip == Captured.nokiaNowPlaying)
        #expect(afterSkip?.trackKey != expected.trackKey)

        // Noise diff: only the timestamp moves.
        let afterNoise = try #require(try state.apply(line: data(Captured.noise)))
        var noiseExpected = Captured.nokiaNowPlaying
        noiseExpected.timestamp = micros(1_793_148_465_454_637)
        #expect(afterNoise == noiseExpected)
        #expect(afterNoise.trackKey == Captured.nokiaNowPlaying.trackKey)
    }

    @Test("Interpolated elapsed during the captured session")
    func interpolation() throws {
        var state = AdapterStreamState()
        try state.apply(line: data(Captured.heyBaby))
        try state.apply(line: data(Captured.rateNull))
        let np = try #require(state.nowPlaying)
        let at = micros(1_793_148_463_301_461).addingTimeInterval(10)
        #expect(abs(try #require(np.elapsed(at: at)) - 74.331999) < 1e-6)
        #expect(abs(try #require(np.progress(at: at)) - 74.331999 / 234.453) < 1e-9)
    }

    @Test("Noise diffs leave the NowPlaying equal except the timestamp", arguments: [Captured.noise, Captured.noiseIDOnly])
    func noiseDiffs(line: String) throws {
        var state = AdapterStreamState()
        let before = try #require(try state.apply(line: data(Captured.nokia)))
        let after = try #require(try state.apply(line: data(line)))
        var normalized = after
        normalized.timestamp = before.timestamp
        #expect(normalized == before)
    }

    @Test("Track change clears fields absent from the new full payload")
    func trackChangeClears() throws {
        var state = AdapterStreamState()
        try state.apply(line: data(Captured.heyBaby))
        try state.apply(line: data(#"{"type":"data","diff":true,"payload":{"artworkData":"AQID/w==","artworkMimeType":"image/jpeg","parentApplicationBundleIdentifier":"com.example.parent"}}"#))
        #expect(state.nowPlaying?.artworkData == Data([1, 2, 3, 255]))
        #expect(state.nowPlaying?.parentBundleID == "com.example.parent")

        let bare = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.spotify.client","title":"NOKIA","playing":false}}"#
        let np = try state.apply(line: data(bare))
        #expect(np == NowPlaying(bundleID: "com.spotify.client", title: "NOKIA", isPlaying: false))
        #expect(Set(state.fields.keys) == ["bundleIdentifier", "title", "playing"])
    }

    @Test("ISO 8601 timestamps with fractional seconds are accepted")
    func fractionalISOTimestamp() throws {
        var state = AdapterStreamState()
        let line = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.spotify.client","title":"T","playing":true,"elapsedTime":1,"timestamp":"2026-10-28T00:41:27.250Z"}}"#
        let np = try #require(try state.apply(line: data(line)))
        #expect(np.timestamp == Date(timeIntervalSince1970: 1_793_148_087.25))
    }

    @Test("Seconds-format fallback (no --micros): elapsedTime, duration, ISO 8601 timestamp")
    func replaySeconds() throws {
        var state = AdapterStreamState()
        #expect(try state.apply(line: data(Captured.empty)) == nil)

        let runaway = try #require(try state.apply(line: data(CapturedSeconds.runawayBaby)))
        #expect(runaway == NowPlaying(
            bundleID: "com.spotify.client",
            title: "Runaway Baby",
            artist: "Bruno Mars",
            album: "Doo-Wops & Hooligans",
            duration: 148.448,
            elapsed: 0.126,
            timestamp: CapturedSeconds.t27,
            isPlaying: true
        ))

        var expected = NowPlaying(
            bundleID: "com.spotify.client",
            title: "exes",
            artist: "Tate McRae",
            album: "THINK LATER",
            duration: 159.4,
            elapsed: 0,
            timestamp: CapturedSeconds.t48,
            isPlaying: true
        )
        #expect(try state.apply(line: data(CapturedSeconds.exes)) == expected)

        expected.isPlaying = false
        #expect(try state.apply(line: data(CapturedSeconds.pause)) == expected)

        expected.elapsed = 2.432
        expected.duration = 159.401
        expected.timestamp = CapturedSeconds.t52
        let paused = try state.apply(line: data(CapturedSeconds.pausedPosition))
        #expect(paused == expected)
        #expect(paused?.playbackRate == 1)
        #expect(paused?.elapsed(at: CapturedSeconds.t52.addingTimeInterval(60)) == 2.432)
    }
}

// MARK: - Folding rules

@Suite("AdapterStreamState: folding rules")
struct AdapterStreamFoldingTests {

    private static func full(_ payload: String) -> String { #"{"type":"data","diff":false,"payload":"# + payload + "}" }
    private static func diff(_ payload: String) -> String { #"{"type":"data","diff":true,"payload":"# + payload + "}" }

    @Test("Payloads that aren't a playable track → nil", arguments: [
        #"{}"#,
        #"{"bundleIdentifier":"com.spotify.client","playing":true}"#, // no title
        #"{"bundleIdentifier":"com.spotify.client","title":"","playing":true}"#, // empty title
        #"{"bundleIdentifier":"com.spotify.client","title":"NOKIA"}"#, // no playing
        #"{"bundleIdentifier":"com.spotify.client","title":"NOKIA","playing":"true"}"#, // playing not a bool
        #"{"title":"NOKIA","playing":true}"#, // no bundle id
        #"{"bundleIdentifier":"com.spotify.client","title":null,"playing":true}"#,
    ])
    func notPlayable(payload: String) throws {
        var state = AdapterStreamState()
        #expect(try state.apply(line: data(Self.full(payload))) == nil)
        #expect(AdapterStreamState.nowPlaying(fromGetOutput: data(payload)) == nil)
    }

    @Test("null removes a key in diff mode")
    func nullRemovesKey() throws {
        var state = AdapterStreamState()
        try state.apply(line: data(Captured.heyBaby))

        let noArtist = try state.apply(line: data(Self.diff(#"{"artist":null,"album":null}"#)))
        var expected = Captured.heyBabyNowPlaying
        expected.artist = nil
        expected.album = nil
        #expect(noArtist == expected)
        #expect(state.fields["artist"] == nil)

        // Removing the title makes it unplayable; setting it again restores the rest.
        #expect(try state.apply(line: data(Self.diff(#"{"title":null}"#))) == nil)
        expected.title = "Back"
        #expect(try state.apply(line: data(Self.diff(#"{"title":"Back"}"#))) == expected)

        // null for a key that isn't there is a no-op.
        #expect(try state.apply(line: data(Self.diff(#"{"artworkData":null}"#))) == expected)
    }

    @Test("null in a full payload doesn't create the key")
    func nullInFullPayload() throws {
        var state = AdapterStreamState()
        try state.apply(line: data(Self.full(#"{"bundleIdentifier":"com.spotify.client","title":"NOKIA","playing":true,"artist":null}"#)))
        #expect(state.fields["artist"] == nil)
        #expect(state.nowPlaying?.artist == nil)
    }

    @Test("A diff before any full payload starts from empty state")
    func diffFirst() throws {
        var state = AdapterStreamState()
        #expect(try state.apply(line: data(Captured.pause)) == nil)
        #expect(state.fields["playing"] as? Bool == false)
    }

    @Test("A line without \"diff\" is treated as a full payload")
    func missingDiffIsFull() throws {
        var state = AdapterStreamState()
        try state.apply(line: data(Captured.heyBaby))
        #expect(try state.apply(line: data(#"{"type":"data","payload":{"playing":false}}"#)) == nil)
        #expect(Set(state.fields.keys) == ["playing"])
    }

    @Test("Non-JSON lines throw notJSON", arguments: [
        "",
        "not json",
        #"{"type":"data","diff":true,"payload":{"playing":"#,
        "null", // top-level fragments aren't allowed in stream lines
        #""data""#,
    ])
    func notJSON(line: String) throws {
        var state = AdapterStreamState()
        try state.apply(line: data(Captured.heyBaby))
        #expect(throws: AdapterStreamState.ParseError.notJSON) {
            try state.apply(line: data(line))
        }
        #expect(state.nowPlaying == Captured.heyBabyNowPlaying, "a bad line must not touch the state")
    }

    @Test("Wrong-shape lines throw unexpectedShape", arguments: [
        "[1,2]",
        "{}",
        #"{"type":"data","diff":false}"#,
        #"{"type":"data","diff":false,"payload":null}"#,
        #"{"type":"data","diff":true,"payload":[]}"#,
        #"{"type":"data","diff":true,"payload":"playing"}"#,
    ])
    func unexpectedShape(line: String) throws {
        var state = AdapterStreamState()
        try state.apply(line: data(Captured.heyBaby))
        #expect(throws: AdapterStreamState.ParseError.unexpectedShape) {
            try state.apply(line: data(line))
        }
        #expect(state.nowPlaying == Captured.heyBabyNowPlaying, "a bad line must not touch the state")
    }

    @Test("Base64 artworkData decodes; invalid base64 → nil artwork", arguments: [
        ("AQID/w==", Data([1, 2, 3, 255]) as Data?),
        ("/9j/4A==", Data([0xFF, 0xD8, 0xFF, 0xE0])), // JPEG magic
        ("not base64!", nil),
    ])
    func artwork(base64: String, expected: Data?) throws {
        var state = AdapterStreamState()
        try state.apply(line: data(Captured.heyBaby))
        let np = try state.apply(line: data(Self.diff(#"{"artworkData":""# + base64 + #"","artworkMimeType":"image/jpeg"}"#)))
        #expect(np?.artworkData == expected)
        #expect(np?.title == Captured.heyBabyNowPlaying.title)
    }

    @Test("Playback rate: positive values pass through, null/0/missing → 1", arguments: [
        ("2", 2.0),
        ("0.5", 0.5),
        ("0", 1.0),
        ("-1", 1.0),
        ("null", 1.0),
    ])
    func playbackRate(json: String, expected: Double) throws {
        var state = AdapterStreamState()
        try state.apply(line: data(Captured.heyBaby))
        #expect(try state.apply(line: data(Self.diff(#"{"playbackRate":"# + json + "}")))?.playbackRate == expected)
    }

    @Test("Micros keys win over seconds keys; zero duration → nil")
    func microsPreferred() throws {
        let payload = #"{"bundleIdentifier":"com.spotify.client","title":"NOKIA","playing":true,"elapsedTimeMicros":5000000,"elapsedTime":99,"durationMicros":0,"duration":200,"timestampEpochMicros":1793148464688529,"timestamp":"2026-10-28T00:41:27Z"}"#
        let np = try #require(AdapterStreamState.nowPlaying(fromGetOutput: data(payload)))
        #expect(np.elapsed == 5)
        #expect(np.duration == nil)
        #expect(np.timestamp == micros(1_793_148_464_688_529))
    }

    @Test("parentApplicationBundleIdentifier maps to parentBundleID and the source chip")
    func parentBundle() throws {
        let payload = #"{"bundleIdentifier":"com.google.Chrome.helper","parentApplicationBundleIdentifier":"com.google.Chrome","title":"Video","playing":true}"#
        let np = try #require(AdapterStreamState.nowPlaying(fromGetOutput: data(payload)))
        #expect(np.parentBundleID == "com.google.Chrome")
        #expect(np.source == .browser)
        #expect(np.elapsed == nil)
        #expect(np.timestamp == nil)
    }
}

// MARK: - get

@Suite("AdapterStreamState.nowPlaying(fromGetOutput:)")
struct AdapterGetOutputTests {

    @Test("Captured get --micros payload")
    func captured() {
        #expect(AdapterStreamState.nowPlaying(fromGetOutput: data(Captured.get)) == Captured.heyBabyNowPlaying)
    }

    @Test("Captured payload with a trailing newline")
    func trailingNewline() {
        #expect(AdapterStreamState.nowPlaying(fromGetOutput: data(Captured.get + "\n")) == Captured.heyBabyNowPlaying)
    }

    @Test("Nothing playing or unparsable → nil", arguments: ["null", "null\n", "", "{}", "[]", "garbage", #""x""#])
    func nothing(output: String) {
        #expect(AdapterStreamState.nowPlaying(fromGetOutput: data(output)) == nil)
    }
}
