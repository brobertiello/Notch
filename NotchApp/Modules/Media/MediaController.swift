import AppKit
import Observation
import os

/// Which source of now-playing data is active (ARCHITECTURE §5 Media, three tiers).
enum MediaBackend: String, Sendable {
    /// Not started, or still running the adapter self-test.
    case starting
    /// mediaremote-adapter stream: any player, full metadata, transport for the now-playing app.
    case adapter
    /// Spotify / Music distributed notifications + AppleScript (art, transport). No browsers.
    case playerNotifications
}

/// The Media module's state and commands. Views read it; the module starts/stops it.
///
/// At start it runs the adapter's self-test: on success it streams from the adapter, otherwise
/// (or if the stream keeps dying) it falls back to player notifications + AppleScript.
@MainActor
@Observable
final class MediaController {
    /// nil when nothing is playing or paused in any player.
    private(set) var nowPlaying: NowPlaying?
    /// Decoded once per artwork change (adapter data, or fetched by the fallback tier).
    private(set) var artwork: NSImage?
    private(set) var backend: MediaBackend = .starting
    /// Players (of the three picker sources) currently running; drives the source chips.
    private(set) var runningSources: Set<MediaSourceKind> = []
    /// Next tracks, when the player exposes them (Apple Music via AppleScript).
    private(set) var upNext: [QueueItem] = []
    /// False when the current player can't report its queue (Spotify, browsers).
    var upNextAvailable: Bool { nowPlaying?.bundleID == MediaSourceKind.musicBundleID }
    /// Recently played (every player), newest first, without the current track.
    private(set) var recentlyPlayed: [PlayedTrack] = []
    @ObservationIgnored private let history = MediaHistory()
    /// Lyrics for the Media page (looked up only while they're showing).
    @ObservationIgnored let lyrics = LyricsService()

    var isPlaying: Bool { nowPlaying?.isPlaying ?? false }

    /// Playback from Notch's own Web page: commands go to it directly, and it adds mute and
    /// Picture in Picture.
    let inApp: InAppPlayback
    var isInApp: Bool { nowPlaying?.isInApp ?? false }
    /// The in-app state while it's what's showing.
    var inAppState: InAppPlayback.State? { isInApp ? inApp.state : nil }

    init(inApp: InAppPlayback = InAppPlayback()) {
        self.inApp = inApp
    }

    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var runner: AdapterRunner?
    @ObservationIgnored private var streamState = AdapterStreamState()
    @ObservationIgnored private let notifications = PlayerNotifications()
    /// Fallback tier: last known state per player, and which one changed most recently.
    @ObservationIgnored private var playerStates: [String: NowPlaying] = [:]
    @ObservationIgnored private var lastChangedPlayer: String?
    @ObservationIgnored private var workspaceObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var artworkTask: Task<Void, Never>?
    @ObservationIgnored private var artworkSource: Data?
    /// Lyrics views showing; while any are, the position is read from the player itself.
    @ObservationIgnored private var exactPositionViewers = 0
    @ObservationIgnored private var positionSyncTask: Task<Void, Never>?

    // MARK: Lifecycle

    func start() {
        guard !isStarted else { return }
        isStarted = true
        recentlyPlayed = history.recent(excluding: nil)
        observeWorkspace()

        guard let paths = AdapterRunner.Paths.bundled() else {
            Logger.media.error("Bundled mediaremote-adapter not found; using player notifications")
            startFallback()
            return
        }
        let runner = AdapterRunner(paths: paths)
        self.runner = runner
        backend = .starting
        startTask = Task { [weak self] in
            let works = await runner.runTest()
            guard let self, isStarted, !Task.isCancelled else { return }
            Logger.media.info("mediaremote-adapter self-test \(works ? "passed" : "failed")")
            if works { startAdapter(runner) } else { startFallback() }
        }
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false
        startTask?.cancel()
        artworkTask?.cancel()
        positionSyncTask?.cancel()
        runner?.stopStream()
        runner = nil
        notifications.stop()
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach(center.removeObserver)
        workspaceObservers.removeAll()

        streamState = AdapterStreamState()
        playerStates = [:]
        lastChangedPlayer = nil
        artworkSource = nil
        nowPlaying = nil
        artwork = nil
        upNext = []
        runningSources = []
        backend = .starting
    }

    #if DEBUG
    /// Shows `MediaDemo`'s tracks in place of the real feed, which stays off until the module
    /// restarts (`media:demo`, for screenshots).
    func showDemo() {
        startTask?.cancel()
        runner?.stopStream()
        runner = nil
        notifications.stop()
        for track in MediaDemo.tracks(now: Date()) { update(track) }
    }
    #endif

    private func startAdapter(_ runner: AdapterRunner) {
        backend = .adapter
        runner.onLine = { [weak self] line in self?.handleStream(line) }
        runner.onGiveUp = { [weak self] in
            Logger.media.error("mediaremote-adapter stream keeps failing; falling back")
            self?.startFallback()
        }
        runner.startStream()
    }

    private func handleStream(_ line: Data) {
        do {
            update(try streamState.apply(line: line))
        } catch {
            Logger.media.error("Unreadable adapter line: \(String(decoding: line.prefix(200), as: UTF8.self))")
        }
    }

    private func startFallback() {
        runner?.stopStream()
        runner = nil
        streamState = AdapterStreamState()
        // Whatever the adapter last reported (possibly a browser) is no longer tracked.
        update(nil)
        backend = .playerNotifications
        notifications.start { [weak self] bundleID, state in
            self?.playerDidChange(bundleID, state)
        }
        // Notifications only arrive on changes; seed from players that are already running.
        for bundleID in [MediaSourceKind.spotifyBundleID, MediaSourceKind.musicBundleID] where PlayerScripts.isRunning(bundleID) {
            Task { [weak self] in
                let state = await PlayerScripts.currentState(bundleID: bundleID)
                guard let self, backend == .playerNotifications, playerStates[bundleID] == nil else { return }
                playerDidChange(bundleID, state)
            }
        }
    }

    private func playerDidChange(_ bundleID: String, _ state: NowPlaying?) {
        // Notifications already queued on main can arrive after stop() or a tier switch.
        guard isStarted, backend == .playerNotifications else { return }
        playerStates[bundleID] = Self.carryingPosition(into: state, from: playerStates[bundleID], now: Date())
        lastChangedPlayer = bundleID
        // Show whichever is playing (most recent first), else the most recently changed.
        let ordered = [lastChangedPlayer].compactMap(\.self) + playerStates.keys.filter { $0 != lastChangedPlayer }.sorted()
        let current = ordered.lazy.compactMap { self.playerStates[$0] }.first(where: \.isPlaying)
            ?? ordered.lazy.compactMap { self.playerStates[$0] }.first
        update(current)
    }

    /// Music's notifications carry no position: keep the previous one (interpolated to now) for
    /// the same track, and start a new track at 0.
    nonisolated static func carryingPosition(into state: NowPlaying?, from previous: NowPlaying?, now: Date) -> NowPlaying? {
        guard var state, state.elapsed == nil else { return state }
        if let previous, previous.trackKey == state.trackKey {
            state.elapsed = previous.elapsed(at: now)
        } else {
            state.elapsed = 0
        }
        state.timestamp = now
        return state
    }

    // MARK: State

    private func update(_ new: NowPlaying?) {
        guard new != nowPlaying else { return }
        let trackChanged = new?.trackKey != nowPlaying?.trackKey
        nowPlaying = new
        if trackChanged {
            upNext = []
            if let new, MediaHistory.records(new, inApp: inApp.state) { history.record(new) }
            recentlyPlayed = history.recent(excluding: new?.trackKey)
        }
        updateArtwork(trackChanged: trackChanged)
        if exactPositionViewers > 0 { syncPosition() }
    }

    // MARK: Exact position (lyrics)

    /// Lyrics views call this as they appear and disappear. While one shows, Spotify's and Music's
    /// position comes from the player (the system feed runs about a second late): after every
    /// playback change, then every `lyricsResync` while playing.
    func needsExactPosition(_ needed: Bool) {
        exactPositionViewers = max(0, exactPositionViewers + (needed ? 1 : -1))
        if exactPositionViewers > 0 {
            syncPosition()
        } else {
            positionSyncTask?.cancel()
            positionSyncTask = nil
        }
    }

    private func syncPosition() {
        positionSyncTask?.cancel()
        guard let bundleID = scriptablePlayer, nowPlaying?.isPlaying == true else {
            positionSyncTask = nil
            return
        }
        positionSyncTask = Task { [weak self] in
            var wait = Theme.Motion.lyricsSyncSettle
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(wait))
                wait = Theme.Motion.lyricsResync
                guard let self, let trackKey = nowPlaying?.trackKey else { return }
                let sent = Date()
                let position = await PlayerScripts.position(bundleID: bundleID)
                let received = Date()
                guard !Task.isCancelled, let position, var current = nowPlaying, current.trackKey == trackKey,
                      current.isPlaying, current.bundleID == bundleID else { return }
                // The reply was read about halfway through the round trip.
                let exact = position + received.timeIntervalSince(sent) / 2 * current.playbackRate
                let drift = exact - (current.elapsed(at: received) ?? exact)
                Logger.media.debug("Position from the player: \(drift, format: .fixed(precision: 2)) s off the feed")
                current.elapsed = exact
                current.timestamp = received
                nowPlaying = current
            }
        }
    }

    private func updateArtwork(trackChanged: Bool) {
        guard let nowPlaying else {
            artworkTask?.cancel()
            artworkSource = nil
            artwork = nil
            return
        }
        if let data = nowPlaying.artworkData {
            guard data != artworkSource else { return }
            artworkSource = data
            artwork = NSImage(data: data)
            if let artwork { history.setArtwork(artwork, for: nowPlaying.trackKey) }
            return
        }
        guard trackChanged else { return }
        // The adapter usually sends art a moment after the track; keep the old art only if
        // the fallback tier can't provide any.
        artworkSource = nil
        artwork = nil
        guard backend == .playerNotifications else { return }
        let bundleID = nowPlaying.bundleID
        let trackKey = nowPlaying.trackKey
        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            guard let data = await PlayerScripts.artwork(bundleID: bundleID), !Task.isCancelled,
                  let self, self.nowPlaying?.trackKey == trackKey else { return }
            artworkSource = data
            artwork = NSImage(data: data)
        }
    }

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                MainActor.assumeIsolated { self?.applicationsChanged(terminated: name == NSWorkspace.didTerminateApplicationNotification ? bundleID : nil) }
            })
        }
        applicationsChanged(terminated: nil)
    }

    private func applicationsChanged(terminated bundleID: String?) {
        let ids = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        runningSources = Set(ids.compactMap { MediaSourceKind(bundleID: $0) }).subtracting([.web])
        if let bundleID, backend == .playerNotifications, playerStates[bundleID] != nil {
            playerDidChange(bundleID, nil)
        }
    }

    // MARK: Commands

    func togglePlayPause() {
        if let controls = inAppControls { return controls.togglePlayback() }
        command(.togglePlayPause, script: .playPause)
    }
    func play() { command(.play, script: .play) }
    func pause() { command(.pause, script: .pause) }
    /// In-app (web) playback skips ±10 s instead of changing track.
    func next() {
        if let controls = inAppControls { return controls.skip(by: InAppPlayback.skipInterval) }
        command(.nextTrack, script: .next)
    }
    func previous() {
        if let controls = inAppControls { return controls.skip(by: -InAppPlayback.skipInterval) }
        command(.previousTrack, script: .previous)
    }
    func toggleMute() { inAppControls?.toggleMute() }
    func togglePictureInPicture() { inAppControls?.togglePictureInPicture() }

    private var inAppControls: (any InAppPlaybackControls)? { isInApp ? inApp.controls : nil }

    func seek(to seconds: TimeInterval) {
        guard var current = nowPlaying else { return }
        // Optimistic, so the scrubber doesn't snap back while the player catches up.
        current.elapsed = seconds
        current.timestamp = Date()
        nowPlaying = current
        if let controls = inAppControls {
            controls.seek(to: seconds)
        } else if backend == .adapter, let runner {
            Task { await runner.seek(to: seconds) }
        } else if let bundleID = scriptablePlayer {
            Task { await PlayerScripts.transport(.seek(seconds), bundleID: bundleID) }
        }
    }

    /// Switches playback to another player (starts it playing). Browsers can't be targeted.
    func select(_ source: MediaSourceKind) {
        let bundleID: String
        switch source {
        case .spotify: bundleID = MediaSourceKind.spotifyBundleID
        case .appleMusic: bundleID = MediaSourceKind.musicBundleID
        case .browser, .web: return
        }
        guard nowPlaying?.source != source, PlayerScripts.isRunning(bundleID) else { return }
        let pauseFirst = isPlaying
        Task { [weak self] in
            // The pause must land before the new player starts, or MediaRemote may route it
            // to the new player.
            if pauseFirst { await self?.deliver(.pause, script: .pause) }
            await PlayerScripts.transport(.play, bundleID: bundleID)
        }
    }

    func play(_ item: QueueItem) {
        guard upNextAvailable else { return }
        Task { [weak self] in
            await PlayerScripts.musicPlay(persistentID: item.id)
            self?.refreshUpNext()
        }
    }

    /// Called by pages that show "Up next" while they're visible.
    func refreshUpNext() {
        guard upNextAvailable, let trackKey = nowPlaying?.trackKey else {
            upNext = []
            return
        }
        Task { [weak self] in
            let items = await PlayerScripts.musicUpNext()
            guard let self, nowPlaying?.trackKey == trackKey else { return }
            upNext = items
        }
    }

    private func command(_ adapterCommand: AdapterRunner.Command, script: PlayerScripts.Transport) {
        Task { await deliver(adapterCommand, script: script) }
    }

    /// Adapter tier: MediaRemote command to the now-playing app. Fallback tier: AppleScript, but
    /// only to Spotify or Music (never to an arbitrary bundle ID).
    private func deliver(_ adapterCommand: AdapterRunner.Command, script: PlayerScripts.Transport) async {
        if backend == .adapter, let runner {
            await runner.send(adapterCommand)
        } else if let bundleID = scriptablePlayer {
            await PlayerScripts.transport(script, bundleID: bundleID)
        }
    }

    private var scriptablePlayer: String? {
        guard let bundleID = nowPlaying?.bundleID,
              [MediaSourceKind.spotifyBundleID, MediaSourceKind.musicBundleID].contains(bundleID) else { return nil }
        return bundleID
    }
}
