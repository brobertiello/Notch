import AppKit
import WebKit

/// Web media: which tab is Now Playing, its art, remote commands and Picture in Picture.
extension WebBrowser: InAppPlaybackControls {
    var nowPlayingTab: WebTab? { tabs.first { $0.id == nowPlayingTabID } }

    /// A report from WebMediaScript. Another frame of the same tab takes over only by playing,
    /// so a paused ad in an iframe can't replace the video that's on.
    func mediaChanged(in tab: WebTab, message: WKScriptMessage) {
        let state = WebMediaState(message: message.body, now: Date())
        if tab.media != nil, let current = tab.mediaFrame, !Self.isSameFrame(current, message.frameInfo),
           state?.isPlaying != true {
            return
        }
        let transition = PictureInPictureTransition(previous: tab.media, current: state)
        tab.setMedia(state, frame: message.frameInfo)
        syncNowPlaying()
        switch transition {
        case .entered: pictureInPictureEntered(in: tab)
        case .exitStarted(let wasPlaying): pictureInPictureExitStarted(in: tab, wasPlaying: wasPlaying)
        case .left: pictureInPictureLeft(in: tab)
        case .none: break
        }
    }

    /// WKFrameInfo has no public identity; WebKit's frame handle has one.
    private static func isSameFrame(_ a: WKFrameInfo, _ b: WKFrameInfo) -> Bool {
        if a.isMainFrame || b.isMainFrame { return a.isMainFrame == b.isMainFrame }
        if let first = a.value(forKey: "_handle") as? NSObject, let second = b.value(forKey: "_handle") as? NSObject {
            return first.isEqual(second)
        }
        return a.request.url == b.request.url
    }

    /// Publishes the tab that most recently started playing (else the one already shown, else
    /// any tab with paused media) to Now Playing; clears it when no tab has media.
    func syncNowPlaying() {
        let withMedia = tabs.filter { $0.media != nil }
        let latest = withMedia.filter { $0.media?.isPlaying == true }
            .max { ($0.mediaStartedAt ?? .distantPast) < ($1.mediaStartedAt ?? .distantPast) }
        guard let tab = latest ?? withMedia.first(where: { $0.id == nowPlayingTabID }) ?? withMedia.last,
              let media = tab.media else {
            nowPlayingTabID = nil
            nowPlaying.clear()
            playback.update(nil)
            return
        }
        nowPlayingTabID = tab.id
        let site = Self.displayHost(tab.url)
        // Before publishing: the Media module hears about it through the system feed, and must
        // already know a private tab is behind it.
        playback.update(InAppPlayback.State(media: media, site: site, isPrivate: tab.isPrivate))
        let item = WebNowPlaying.Item(media: media, tabTitle: tab.displayTitle, site: site, isPrivate: tab.isPrivate)
        nowPlaying.publish(item, artwork: tab.isPrivate ? nil : artwork(for: tab, media), handlers: WebNowPlaying.Handlers(
            toggle: { [weak self] in self?.mediaCommand("toggle") },
            play: { [weak self] in self?.mediaCommand("play") },
            pause: { [weak self] in self?.mediaCommand("pause") },
            skip: { [weak self] in self?.mediaCommand("skip", $0) },
            seek: { [weak self] in self?.mediaCommand("seek", $0) }
        ))
    }

    /// "www.example.com" → "example.com".
    private static func displayHost(_ url: URL?) -> String? {
        guard let host = url?.host(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private func mediaCommand(_ name: String, _ value: Double? = nil, in tab: WebTab? = nil) {
        guard let tab = tab ?? nowPlayingTab, let frame = tab.mediaFrame else { return }
        tab.webView.evaluateJavaScript(WebMediaScript.command(name, value), in: frame, in: .defaultClient)
    }

    // MARK: Artwork

    private func artwork(for tab: WebTab, _ media: WebMediaState) -> NSImage? {
        if let url = media.artworkURL {
            if let image = artworkLoader.cached(url) { return image }
            artworkLoader.load(url) { [weak self] image in
                if image != nil { self?.syncNowPlaying() }
            }
        }
        return pageArtwork(for: tab)
    }

    /// og:image or touch icon, else a snapshot of the page — looked up once per page.
    private func pageArtwork(for tab: WebTab) -> NSImage? {
        let key = tab.urlString
        if tab.pageArtworkKey == key { return tab.pageArtwork }
        tab.pageArtworkKey = key
        tab.pageArtwork = nil
        tab.webView.evaluateJavaScript(WebMediaScript.pageArtwork, in: nil, in: .defaultClient) { [weak self, weak tab] result in
            guard let self, let tab, tab.pageArtworkKey == key else { return }
            let url = ((try? result.get()) as? String).flatMap(URL.init(string:)).flatMap { WebSite.isWeb($0) ? $0 : nil }
            guard let url else { return snapshot(tab, key: key) }
            artworkLoader.load(url) { [weak self, weak tab] image in
                guard let self, let tab, tab.pageArtworkKey == key else { return }
                guard let image else { return snapshot(tab, key: key) }
                tab.pageArtwork = image
                syncNowPlaying()
            }
        }
        return nil
    }

    /// A centered square of the page, to fit the square artwork.
    private func snapshot(_ tab: WebTab, key: String) {
        let bounds = tab.webView.bounds
        let side = min(bounds.width, bounds.height)
        let configuration = WKSnapshotConfiguration()
        configuration.rect = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
        tab.webView.takeSnapshot(with: configuration) { [weak self, weak tab] image, _ in
            MainActor.assumeIsolated {
                guard let self, let tab, tab.pageArtworkKey == key, let image else { return }
                tab.pageArtwork = image
                self.syncNowPlaying()
            }
        }
    }

    // MARK: InAppPlaybackControls

    func togglePlayback() { mediaCommand("toggle") }
    func skip(by seconds: Double) { mediaCommand("skip", seconds) }
    func seek(to seconds: Double) { mediaCommand("seek", seconds) }
    func toggleMute() { mediaCommand("mute") }
    func toggleMute(in tab: WebTab) { mediaCommand("mute", in: tab) }

    func togglePictureInPicture() {
        guard let tab = nowPlayingTab else { return }
        togglePictureInPicture(in: tab)
    }

    // MARK: Picture in Picture

    /// Into Picture in Picture: the video flies out of the page to its corner, then the notch
    /// closes. Back: the notch opens on the tab first, and the video returns once the page is
    /// on screen to receive it.
    func togglePictureInPicture(in tab: WebTab) {
        guard let media = tab.media, media.hasVideo else { return }
        guard media.isPictureInPicture else { return mediaCommand("pip", in: tab) }
        pictureInPictureReturn = PictureInPictureReturn(tabID: tab.id, resumes: media.isPlaying)
        select(tab.id)
        NotchCommands.open(.web)
        Task { [weak self, weak tab] in
            try? await Task.sleep(for: .seconds(Theme.Motion.pictureInPictureReturn))
            guard let self, let tab, pictureInPictureReturn?.tabID == tab.id else { return }
            mediaCommand("pip", in: tab)
        }
    }

    private func pictureInPictureEntered(in tab: WebTab) {
        // Once the video has landed in its own window, the notch gets out of the way.
        Task { [weak tab] in
            try? await Task.sleep(for: .seconds(Theme.Motion.pictureInPictureSettle))
            guard tab?.media?.isPictureInPicture == true else { return }
            NotchCommands.closePanel()
        }
    }

    /// The Picture in Picture window's own "back" button (a ✕ pauses first and stays closed).
    /// The parked page sits where the notch shows it, so the video is already flying there;
    /// the notch opens to receive it.
    private func pictureInPictureExitStarted(in tab: WebTab, wasPlaying: Bool) {
        guard pictureInPictureReturn?.tabID != tab.id, wasPlaying else { return }
        pictureInPictureReturn = PictureInPictureReturn(tabID: tab.id, resumes: true)
        select(tab.id)
        NotchCommands.open(.web)
    }

    private func pictureInPictureLeft(in tab: WebTab) {
        guard let pending = pictureInPictureReturn, pending.tabID == tab.id else { return }
        pictureInPictureReturn = nil
        if pending.resumes, tab.media?.isPlaying == false { mediaCommand("play", in: tab) }
    }
}
