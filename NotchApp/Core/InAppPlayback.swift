import Foundation
import Observation

/// What a module playing media inside Notch itself (the Web page's tabs) can be asked to do.
@MainActor
protocol InAppPlaybackControls: AnyObject {
    func togglePlayback()
    func skip(by seconds: Double)
    func seek(to seconds: Double)
    func toggleMute()
    /// Into Picture in Picture, or back into the notch.
    func togglePictureInPicture()
}

/// Playback produced inside the app. The Web module publishes it to macOS Now Playing (so it
/// reaches the Media module like any other player, and media keys reach it); this object
/// carries what MediaRemote can't — mute, Picture in Picture, ±10 s — between the two modules.
@MainActor
@Observable
final class InAppPlayback {
    struct State: Equatable {
        var isPlaying = false
        var isMuted = false
        var hasVideo = false
        var isPictureInPicture = false
        /// "example.com" — where it's playing.
        var site: String?
        /// Playing in a private tab: nothing about it is shown or recorded.
        var isPrivate = false
    }

    /// nil while nothing in the app is playing or paused.
    private(set) var state: State?
    @ObservationIgnored weak var controls: (any InAppPlaybackControls)?

    static let skipInterval: Double = 10

    func update(_ state: State?) {
        if state != self.state { self.state = state }
    }
}
