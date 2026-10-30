import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 Web — media in tabs reaches Now Playing (the Media module's player, media
/// keys) with ±10 s, mute and Picture in Picture; downloads go to the Shelf (installers
/// refused); per-site zoom and mobile site; the blocked pop-up log. Pure parts only.

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func report(_ state: String, time: Double = 0, duration: Double? = 60, pip: Bool = false,
                    event: String? = nil, extra: [String: Any] = [:]) -> [String: Any] {
    var body: [String: Any] = ["state": state, "time": time, "rate": 1, "muted": false, "video": true, "pip": pip]
    if let duration { body["duration"] = duration }
    if let event { body["event"] = event }
    return body.merging(extra) { $1 }
}

private func state(_ body: [String: Any], at date: Date = t0) -> WebMediaState? {
    WebMediaState(message: body, now: date)
}

// MARK: - WebMediaState

struct WebMediaStateTests {
    @Test func readsAReport() throws {
        let media = try #require(state(report("playing", time: 12, extra: [
            "title": " Episode 4 ", "artist": "Channel", "artwork": "https://example.com/a.jpg", "muted": true,
        ])))
        #expect(media.isPlaying)
        #expect(media.time == 12)
        #expect(media.duration == 60)
        #expect(media.title == "Episode 4")
        #expect(media.artist == "Channel")
        #expect(media.artworkURL?.absoluteString == "https://example.com/a.jpg")
        #expect(media.isMuted)
        #expect(media.hasVideo)
    }

    @Test func noneAndGarbageAreNil() {
        #expect(state(["state": "none"]) == nil)
        #expect(WebMediaState(message: "nope", now: t0) == nil)
        #expect(WebMediaState(message: ["time": 3], now: t0) == nil)
    }

    @Test func liveStreamsHaveNoDuration() throws {
        #expect(try #require(state(report("playing", duration: nil))).duration == nil)
        #expect(try #require(state(report("playing", duration: 0))).duration == nil)
    }

    @Test func blankTitlesAndNonWebArtworkAreDropped() throws {
        let media = try #require(state(report("paused", extra: ["title": "   ", "artwork": "data:image/png;base64,AAAA"])))
        #expect(media.title == nil)
        #expect(media.artworkURL == nil)
    }

    @Test func elapsedAdvancesOnlyWhilePlayingAndStopsAtTheEnd() throws {
        let playing = try #require(state(report("playing", time: 10, duration: 20)))
        #expect(playing.elapsed(at: t0.addingTimeInterval(4)) == 14)
        #expect(playing.elapsed(at: t0.addingTimeInterval(60)) == 20)
        let paused = try #require(state(report("paused", time: 10)))
        #expect(paused.elapsed(at: t0.addingTimeInterval(4)) == 10)
    }

    @Test func playbackRateScalesElapsed() throws {
        let fast = try #require(state(report("playing", time: 0, duration: nil, extra: ["rate": 2])))
        #expect(fast.elapsed(at: t0.addingTimeInterval(3)) == 6)
    }

    @Test func commandScriptCallsTheMediaCommand() {
        #expect(WebMediaScript.command("skip", 10).contains("__notchMediaCommand(\"skip\", 10.0)"))
        #expect(WebMediaScript.command("toggle").contains("__notchMediaCommand(\"toggle\", null)"))
    }
}

// MARK: - Picture in Picture transitions

struct PictureInPictureTransitionTests {
    private func transition(_ previous: [String: Any]?, _ current: [String: Any]?) -> PictureInPictureTransition {
        PictureInPictureTransition(previous: previous.flatMap { state($0) }, current: current.flatMap { state($0) })
    }

    @Test func enteringIsReportedWhenTheWindowAppears() {
        // The mode change comes first, while the video starts to move; nothing happens yet.
        #expect(transition(report("playing"), report("playing", pip: true, event: "webkitpresentationmodechanged")) == .none)
        #expect(transition(report("playing", pip: true), report("playing", pip: true, event: "enterpictureinpicture")) == .entered)
    }

    @Test func backButtonStartsAReturnWhilePlaying() {
        // WebKit pauses a video returning to a hidden page — after the mode change.
        let start = transition(report("playing", pip: true), report("paused", pip: true, event: "webkitpresentationmodechanged"))
        #expect(start == .exitStarted(wasPlaying: true))
        #expect(transition(report("paused", pip: true), report("paused", event: "leavepictureinpicture")) == .left)
    }

    @Test func closeButtonPausesFirst() {
        let paused = report("paused", pip: true, event: "pause")
        #expect(transition(report("playing", pip: true), paused) == .none)
        #expect(transition(paused, report("paused", pip: true, event: "webkitpresentationmodechanged")) == .exitStarted(wasPlaying: false))
    }

    @Test func theElementGoingAwayLeaves() {
        #expect(transition(report("playing", pip: true), nil) == .left)
        #expect(transition(report("playing"), nil) == .none)
    }
}

// MARK: - Downloads

struct DownloadPolicyTests {
    @Test func appsInstallersAndScriptsAreBlocked() {
        for name in ["Setup.dmg", "Player.pkg", "Codec.app", "run.command", "install.sh", "x.exe", "Free.MSI", "p.mobileconfig",
                     "link.webloc", "tool.terminal", "a.scpt", "w.workflow"] {
            #expect(DownloadPolicy.isBlocked(filename: name, mimeType: nil), "\(name)")
        }
    }

    @Test func aHiddenSecondExtensionIsBlocked() {
        #expect(DownloadPolicy.isBlocked(filename: "movie.mp4.app", mimeType: "video/mp4"))
        #expect(DownloadPolicy.isBlocked(filename: "invoice.pdf.command", mimeType: nil))
    }

    @Test func installerTypesAreBlockedWhateverTheName() {
        #expect(DownloadPolicy.isBlocked(filename: "video.mp4", mimeType: "application/x-apple-diskimage"))
        #expect(DownloadPolicy.isBlocked(filename: "file", mimeType: "application/x-msdownload; charset=binary"))
    }

    @Test func documentsMediaAndArchivesAreAsked() {
        for name in ["paper.pdf", "song.mp3", "clip.mp4", "photos.zip", "notes.txt", "sheet.xlsx", "README"] {
            #expect(!DownloadPolicy.isBlocked(filename: name, mimeType: nil), "\(name)")
        }
    }

    @Test func namesAreMadeSafe() {
        #expect(DownloadPolicy.sanitized("../../etc/passwd") == "-..-etc-passwd")
        #expect(DownloadPolicy.sanitized("a:b.txt") == "a-b.txt")
        #expect(DownloadPolicy.sanitized("  ") == "Download")
        #expect(DownloadPolicy.sanitized(".hidden") == "hidden")
    }

    @Test func messagesSayWhatHappened() {
        var item = WebDownloadItem(filename: "a.zip", size: 2048, site: "example.com", status: .asking)
        #expect(item.message == "Download a.zip (2 KB) from example.com?")
        item.status = .saved
        #expect(item.message == "a.zip is on the Shelf")
        item.status = .blocked
        #expect(item.message.hasPrefix("Blocked a.zip"))
    }
}

// MARK: - Zoom, mobile site, blocked log

struct WebZoomTests {
    @Test func stepsThroughTheLevels() {
        #expect(WebZoom.step(1, by: 1) == 1.1)
        #expect(WebZoom.step(1, by: -1) == 0.9)
        #expect(WebZoom.step(3, by: 1) == 3)
        #expect(WebZoom.step(0.5, by: -1) == 0.5)
        // Between levels: the next one in that direction.
        #expect(WebZoom.step(1.2, by: 1) == 1.25)
        #expect(WebZoom.step(1.2, by: -1) == 1.1)
    }

    @Test func clampsAndLabels() {
        #expect(WebZoom.clamped(9) == 3)
        #expect(WebZoom.clamped(.nan) == 1)
        #expect(WebZoom.label(1.25) == "125%")
    }

    @Test func siteSettingsKeepZoomAndMobile() throws {
        var settings = WebSiteSettings()
        #expect(settings.isDefault)
        settings.zoom = 1.25
        settings.mobile = true
        #expect(!settings.isDefault)
        #expect(settings.summary == "Zoom 125% · Mobile site")
        let decoded = try JSONDecoder().decode(WebSiteSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded == settings)
        // Older saves have neither key.
        let old = try JSONDecoder().decode(WebSiteSettings.self, from: Data(#"{"allowsRedirects":true}"#.utf8))
        #expect(old.zoom == 1)
        #expect(!old.mobile)
        #expect(old.allowsRedirects)
    }

    @Test func blockedLogLabels() {
        let notice = WebNotice(kind: .popup, tabID: UUID(), url: URL(string: "https://ads.example.com/x"), site: "site.com")
        let text = WebBlockedLogLabel.text(notice, now: notice.blockedAt)
        #expect(text.hasPrefix("Pop-up · ads.example.com — from site.com, "))
        let blank = WebNotice(kind: .redirect, tabID: UUID(), url: nil, site: "")
        #expect(WebBlockedLogLabel.text(blank).hasPrefix("Redirect · blank window, "))
    }
}

// MARK: - Media source

struct InAppMediaSourceTests {
    @Test func notchItselfIsTheWebSource() throws {
        let own = try #require(Bundle.main.bundleIdentifier)
        #expect(MediaSourceKind(bundleID: own) == .web)
        let playing = NowPlaying(bundleID: own, title: "Clip", isPlaying: true)
        #expect(playing.isInApp)
        #expect(playing.sourceName == "Web")
        #expect(!NowPlaying(bundleID: MediaSourceKind.spotifyBundleID, title: "Song", isPlaying: true).isInApp)
    }
}
