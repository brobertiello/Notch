import SwiftUI

/// Now playing from any player (SPEC §2.2 Media): Home card, Media page, and the
/// now-playing ears + peek while something is playing (SPEC §1.1, priority 4).
@MainActor
final class MediaModule: NotchModule {
    let id = ModuleID.media
    let title = "Media"
    let icon = "music.note"
    let summary = "Spotify, Apple Music, browser and Web page audio"
    let tabSide = TabSide.left

    let controller: MediaController
    var tabIndicator: TabIndicator? { controller.isPlaying ? .dot(Theme.Colors.statusDone) : nil }
    var activity: ModuleActivity? {
        switch controller.backend {
        case .adapter: ModuleActivity(detail: "Now-playing stream, no polling", level: .background)
        case .playerNotifications: ModuleActivity(detail: "Player notifications", level: .background)
        case .starting: nil
        }
    }
    let volume = SystemVolume()

    private let activityCenter: ActivityCenter
    private var playingLoop: ObservationLoop?
    private var isPublished = false

    private static let activityID = "media.nowPlaying"

    init(activityCenter: ActivityCenter, inApp: InAppPlayback) {
        self.activityCenter = activityCenter
        controller = MediaController(inApp: inApp)
    }

    func start() {
        controller.start()
        volume.start()
        playingLoop = ObservationLoop(read: { [weak self] in _ = self?.controller.isPlaying }) { [weak self] in
            self?.syncActivity()
        }
        syncActivity()
    }

    func stop() {
        playingLoop?.cancel()
        playingLoop = nil
        controller.stop()
        volume.stop()
        activityCenter.retract(id: Self.activityID)
        isPublished = false
    }

    func pageView() -> AnyView {
        AnyView(MediaPage(controller: controller, volume: volume))
    }

    func homeCard() -> AnyView? {
        AnyView(MediaHomeCard(controller: controller))
    }

    /// Ears and peek show only while playing. The views observe the controller themselves,
    /// so track changes don't require republishing.
    private func syncActivity() {
        let playing = controller.isPlaying
        guard playing != isPublished else { return }
        isPublished = playing
        if playing {
            activityCenter.publish(LiveActivity(
                id: Self.activityID, kind: .nowPlaying, moduleID: .media, width: Theme.Size.closedWidthMusic,
                leftEar: AnyView(MediaEarLeft(controller: controller)),
                rightEar: AnyView(MediaEarRight(controller: controller)),
                peek: AnyView(MediaPeek(controller: controller)),
                onSwipe: { [weak controller] direction in
                    switch direction {
                    case .left: controller?.previous()
                    case .right: controller?.next()
                    case .up, .down: return false
                    }
                    return true
                }
            ))
        } else {
            activityCenter.retract(id: Self.activityID)
        }
    }
}
