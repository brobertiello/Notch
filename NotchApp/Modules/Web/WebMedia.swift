import AppKit
import MediaPlayer
import WebKit

/// What a tab's media element is doing, as WebMediaScript reports it. Pure — tested.
struct WebMediaState: Equatable, Sendable {
    enum Playback: String, Sendable { case playing, paused, ended }

    var playback: Playback
    /// Seconds at `reportedAt`.
    var time: Double
    /// nil for live streams.
    var duration: Double?
    var rate: Double = 1
    var isMuted = false
    var hasVideo = false
    var isPictureInPicture = false
    /// From the page's Media Session metadata, when it sets any.
    var title: String?
    var artist: String?
    /// Media Session artwork, or the video's poster.
    var artworkURL: URL?
    /// The media event behind this report ("enterpictureinpicture", …).
    var event: String?
    var reportedAt: Date

    var isPlaying: Bool { playback == .playing }

    /// nil for `{state: "none"}` (the element went away) or anything unreadable.
    init?(message body: Any, now: Date) {
        guard let object = body as? [String: Any], let state = object["state"] as? String,
              let playback = Playback(rawValue: state) else { return nil }
        func number(_ key: String) -> Double? {
            (object[key] as? NSNumber).map(\.doubleValue).flatMap { $0.isFinite ? $0 : nil }
        }
        func text(_ key: String) -> String? {
            (object[key] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        self.playback = playback
        time = max(0, number("time") ?? 0)
        duration = number("duration").flatMap { $0 > 0 ? $0 : nil }
        rate = number("rate").flatMap { $0 > 0 ? $0 : nil } ?? 1
        isMuted = object["muted"] as? Bool ?? false
        hasVideo = object["video"] as? Bool ?? false
        isPictureInPicture = object["pip"] as? Bool ?? false
        title = text("title")
        artist = text("artist")
        artworkURL = text("artwork").flatMap(URL.init(string:)).flatMap { WebSite.isWeb($0) ? $0 : nil }
        event = text("event")
        reportedAt = now
    }

    init(playback: Playback, time: Double, duration: Double?, reportedAt: Date) {
        self.playback = playback
        self.time = time
        self.duration = duration
        self.reportedAt = reportedAt
    }

    /// Position interpolated to `date` while playing, clamped to the duration.
    func elapsed(at date: Date) -> Double {
        var value = time
        if isPlaying { value += max(0, date.timeIntervalSince(reportedAt)) * rate }
        if let duration { value = min(value, duration) }
        return max(0, value)
    }
}

/// Picture in Picture moments, read from two consecutive media reports. Pure — tested.
///
/// WebKit reports the mode change as a video starts moving into its window and
/// `enterpictureinpicture` as the window appears (the video then flies to its corner). Leaving,
/// the mode change comes first — while the report still says Picture in Picture — and
/// `leavepictureinpicture` once the video is back in the page. The window's ✕ pauses the video
/// before asking to leave; its "back" button doesn't, so a video still playing when the mode
/// changes is heading back to the page.
enum PictureInPictureTransition: Equatable {
    case entered
    case exitStarted(wasPlaying: Bool)
    case left
    case none

    init(previous: WebMediaState?, current: WebMediaState?) {
        let was = previous?.isPictureInPicture ?? false
        switch current?.event {
        case "enterpictureinpicture": self = .entered
        case "leavepictureinpicture": self = .left
        case "webkitpresentationmodechanged" where was: self = .exitStarted(wasPlaying: previous?.isPlaying ?? false)
        default: self = was && current?.isPictureInPicture != true ? .left : .none
        }
    }
}

/// A video on its way back from Picture in Picture into the notch.
struct PictureInPictureReturn: Equatable {
    let tabID: UUID
    /// WebKit pauses a video returning to a page that's out of sight; play it again on arrival.
    var resumes: Bool
}

/// Watches media elements in every frame (in its own script world, so pages can't see or break
/// it) and reports the one that matters: the latest that started playing with sound, else the
/// latest that played at all. Muted autoplaying ads don't take over a video with sound. Only
/// media events drive it — no timers. Commands come back through `__notchMediaCommand`.
enum WebMediaScript {
    static let messageName = "notchMedia"

    static func command(_ name: String, _ value: Double? = nil) -> String {
        "window.__notchMediaCommand ? window.__notchMediaCommand(\(String(reflecting: name)), \(value.map { String($0) } ?? "null")) : false"
    }

    /// The page's own picture for the Now Playing art (main frame).
    static let pageArtwork = """
    (() => {
      const pick = s => { const el = document.querySelector(s); return el && (el.content || el.href) || null; };
      const url = pick('meta[property="og:image"]') || pick('meta[name="twitter:image"]') || pick('link[rel~="apple-touch-icon"]');
      try { return url ? new URL(url, location.href).href : null; } catch (e) { return null; }
    })()
    """

    static let script = """
    (() => {
      if (window.__notchMedia) return;
      window.__notchMedia = true;
      const post = m => { try { window.webkit.messageHandlers.\(messageName).postMessage(m); } catch (e) {} };
      let active = null;
      let reportedNone = true;
      const audible = el => !el.muted && el.volume > 0;
      const playing = el => !!el && !el.paused && !el.ended;
      const area = a => { const m = /(\\d+)x(\\d+)/.exec(a.sizes || ''); return m ? +m[1] * +m[2] : 0; };
      const abs = u => { try { return u ? new URL(u, location.href).href : null; } catch (e) { return null; } };

      function report(type) {
        if (!active || !active.isConnected) {
          active = null;
          if (!reportedNone) { reportedNone = true; post({ state: 'none' }); }
          return;
        }
        reportedNone = false;
        const md = navigator.mediaSession && navigator.mediaSession.metadata;
        let artwork = null;
        if (md && md.artwork && md.artwork.length) artwork = abs([...md.artwork].sort((a, b) => area(b) - area(a))[0].src);
        if (!artwork && active.poster) artwork = abs(active.poster);
        const d = active.duration;
        post({
          state: active.ended ? 'ended' : active.paused ? 'paused' : 'playing',
          time: active.currentTime || 0,
          duration: isFinite(d) && d > 0 ? d : null,
          rate: active.playbackRate || 1,
          muted: !audible(active),
          video: active instanceof HTMLVideoElement && active.videoWidth > 0,
          pip: active.webkitPresentationMode === 'picture-in-picture' || document.pictureInPictureElement === active,
          title: md && md.title || null,
          artist: md && md.artist || null,
          artwork,
          event: type || null
        });
      }

      function onEvent(event) {
        const el = event.target;
        if (!(el instanceof HTMLMediaElement)) return;
        if (el !== active) {
          const takesOver = event.type === 'play' || event.type === 'playing' || event.type === 'volumechange';
          if (!takesOver || !playing(el)) return;
          if (active && playing(active) && audible(active) && !audible(el)) return;
          active = el;
        }
        report(event.type);
      }
      for (const type of ['play', 'playing', 'pause', 'ended', 'seeked', 'ratechange', 'durationchange', 'loadedmetadata',
                          'volumechange', 'emptied', 'webkitpresentationmodechanged', 'enterpictureinpicture',
                          'leavepictureinpicture']) {
        document.addEventListener(type, onEvent, true);
      }
      window.addEventListener('pagehide', () => { active = null; report(); });

      window.__notchMediaCommand = (name, value) => {
        const el = active;
        if (!el) return false;
        const ignore = p => { if (p && p.catch) p.catch(() => {}); };
        switch (name) {
          case 'toggle': ignore(el.paused ? el.play() : el.pause()); break;
          case 'play': ignore(el.play()); break;
          case 'pause': el.pause(); break;
          case 'skip': {
            const end = isFinite(el.duration) ? el.duration : Infinity;
            el.currentTime = Math.max(0, Math.min(end, el.currentTime + value));
            break;
          }
          case 'seek': el.currentTime = Math.max(0, value); break;
          case 'mute':
            if (audible(el)) { el.muted = true; } else { el.muted = false; if (el.volume === 0) el.volume = 1; }
            break;
          case 'pip':
            if (el.webkitPresentationMode === 'picture-in-picture') el.webkitSetPresentationMode('inline');
            else if (document.pictureInPictureElement) ignore(document.exitPictureInPicture());
            else if (el.requestPictureInPicture) ignore(el.requestPictureInPicture());
            break;
          default: return false;
        }
        return true;
      };
    })();
    """
}

/// Publishes the browser's current media to macOS Now Playing and takes the media keys and
/// remote commands while it's there. Clearing it hands both back to whichever player is next.
@MainActor
final class WebNowPlaying {
    struct Item: Equatable {
        var title: String
        var artist: String
        var state: WebMediaState
    }

    /// The remote commands, routed to the browser.
    struct Handlers {
        var toggle: () -> Void
        var play: () -> Void
        var pause: () -> Void
        var skip: (Double) -> Void
        var seek: (Double) -> Void
    }

    private var handlers: Handlers?
    private var isRegistered = false
    private var artwork: NSImage?
    private var item: Item?

    func publish(_ item: Item, artwork: NSImage?, handlers: Handlers) {
        self.handlers = handlers
        registerCommands()
        guard item != self.item || artwork !== self.artwork else { return }
        self.item = item
        self.artwork = artwork
        let state = item.state
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: item.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: state.elapsed(at: Date()),
            MPNowPlayingInfoPropertyPlaybackRate: state.isPlaying ? state.rate : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1,
            MPNowPlayingInfoPropertyMediaType: (state.hasVideo ? MPNowPlayingInfoMediaType.video : .audio).rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: state.duration == nil,
        ]
        if let duration = state.duration { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let artwork { info[MPMediaItemPropertyArtwork] = Self.mediaArtwork(artwork) }
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        center.playbackState = state.isPlaying ? .playing : .paused
    }

    /// MediaPlayer asks for the image on its own queue, so the closure can't be main-actor bound.
    private nonisolated static func mediaArtwork(_ image: NSImage) -> MPMediaItemArtwork {
        nonisolated(unsafe) let image = image
        return MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
    }

    func clear() {
        guard item != nil || isRegistered else { return }
        item = nil
        artwork = nil
        handlers = nil
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
        unregisterCommands()
    }

    private func registerCommands() {
        guard !isRegistered else { return }
        isRegistered = true
        let center = MPRemoteCommandCenter.shared()
        func route(_ command: MPRemoteCommand, _ action: @escaping @MainActor @Sendable (WebNowPlaying) -> Void) {
            command.isEnabled = true
            command.addTarget(handler: Self.handler { [weak self] in if let self { action(self) } })
        }
        route(center.togglePlayPauseCommand) { $0.handlers?.toggle() }
        route(center.playCommand) { $0.handlers?.play() }
        route(center.pauseCommand) { $0.handlers?.pause() }
        // The media keys' ⏮ / ⏭ skip within the video.
        route(center.nextTrackCommand) { $0.handlers?.skip(InAppPlayback.skipInterval) }
        route(center.previousTrackCommand) { $0.handlers?.skip(-InAppPlayback.skipInterval) }
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: InAppPlayback.skipInterval)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: InAppPlayback.skipInterval)]
        route(center.skipForwardCommand) { $0.handlers?.skip(InAppPlayback.skipInterval) }
        route(center.skipBackwardCommand) { $0.handlers?.skip(-InAppPlayback.skipInterval) }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget(handler: Self.positionHandler { [weak self] in self?.handlers?.seek($0) })
    }

    /// MediaPlayer calls command handlers on its own queue; they hop to the main actor.
    private nonisolated static func handler(_ action: @escaping @MainActor @Sendable () -> Void)
        -> (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        { _ in
            Task { @MainActor in action() }
            return .success
        }
    }

    private nonisolated static func positionHandler(_ action: @escaping @MainActor @Sendable (Double) -> Void)
        -> (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        { event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor in action(position) }
            return .success
        }
    }

    private func unregisterCommands() {
        guard isRegistered else { return }
        isRegistered = false
        let center = MPRemoteCommandCenter.shared()
        for command in [center.togglePlayPauseCommand, center.playCommand, center.pauseCommand, center.nextTrackCommand,
                        center.previousTrackCommand, center.skipForwardCommand, center.skipBackwardCommand,
                        center.changePlaybackPositionCommand] {
            command.removeTarget(nil)
            command.isEnabled = false
        }
    }
}

/// Now Playing art for web media: the page's Media Session artwork or poster, else its
/// og:image / touch icon, else a snapshot of the page. Fetched without cookies, cached per URL.
@MainActor
final class WebArtworkLoader {
    private var cache: [URL: NSImage] = [:]
    private var inFlight: Set<URL> = []
    private static let session = URLSession(configuration: .ephemeral)
    private static let cacheLimit = 24

    func cached(_ url: URL) -> NSImage? { cache[url] }

    /// Calls `completion` on the main actor with the image, or nil if it can't be loaded.
    func load(_ url: URL, completion: @escaping @MainActor (NSImage?) -> Void) {
        if let image = cache[url] { return completion(image) }
        guard !inFlight.contains(url) else { return }
        inFlight.insert(url)
        Task { [weak self] in
            var request = URLRequest(url: url, timeoutInterval: 10)
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            let data = try? await Self.session.data(for: request).0
            guard let self else { return }
            inFlight.remove(url)
            let image = data.flatMap(NSImage.init(data:))
            if let image {
                if cache.count >= Self.cacheLimit { cache.removeAll() }
                cache[url] = image
            }
            completion(image)
        }
    }

    func clear() {
        cache = [:]
        inFlight = []
    }
}

extension WebNowPlaying.Item {
    static let privateTitle = "Private Tab"
    private static let genericArtist = "Web"

    /// What a tab's media publishes to macOS Now Playing, which every app (and Notch's own
    /// Recently played) can read. A private tab publishes only what the transport needs —
    /// playing or paused, position, duration — never the title, artist, site or artwork.
    init(media: WebMediaState, tabTitle: String, site: String?, isPrivate: Bool) {
        if isPrivate {
            var redacted = media
            redacted.title = nil
            redacted.artist = nil
            redacted.artworkURL = nil
            self.init(title: Self.privateTitle, artist: Self.genericArtist, state: redacted)
        } else {
            self.init(title: media.title ?? tabTitle, artist: media.artist ?? site ?? Self.genericArtist, state: media)
        }
    }
}

extension InAppPlayback.State {
    /// What a tab's media tells the Media module.
    init(media: WebMediaState, site: String?, isPrivate: Bool) {
        self.init(isPlaying: media.isPlaying, isMuted: media.isMuted, hasVideo: media.hasVideo,
                  isPictureInPicture: media.isPictureInPicture, site: isPrivate ? nil : site, isPrivate: isPrivate)
    }
}
