#if DEBUG
import AppKit
import Testing
@testable import Notch

/// The sample tracks a Debug build can show (`media:demo`) so the panel can be captured for the
/// README without playing, or revealing, anything of the owner's.
@Suite("Media demo tracks")
struct MediaDemoTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("The last track is the one playing, part-way through")
    func lastIsPlaying() throws {
        let tracks = MediaDemo.tracks(now: now)
        let current = try #require(tracks.last)
        #expect(current.isPlaying)
        let duration = try #require(current.duration)
        let elapsed = try #require(current.elapsed(at: now))
        #expect(elapsed > 0 && elapsed < duration)
    }

    @Test("Several distinct tracks, so Recently played has rows")
    func distinctTracks() {
        let tracks = MediaDemo.tracks(now: now)
        #expect(tracks.count >= 4)
        #expect(Set(tracks.map(\.trackKey)).count == tracks.count)
    }

    @Test("Every track carries artwork that decodes")
    func artworkDecodes() {
        for track in MediaDemo.tracks(now: now) {
            #expect(track.artworkData.flatMap(NSImage.init(data:)) != nil, "\(track.title)")
        }
    }

    @Test("They come from a player Notch never scripts")
    func neverScripted() {
        for track in MediaDemo.tracks(now: now) {
            #expect(track.source == .browser)
        }
    }
}
#endif
