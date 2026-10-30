import Foundation
import Testing
@testable import Notch

/// Spec: Tools › Clipboard — pinned snippets stay on top and aren't evicted; search filters.

private func item(_ text: String, app: String? = nil, pinned: Bool = false) -> ClipboardItem {
    ClipboardItem(id: UUID(), kind: .text, text: text, sourceApp: app, copiedAt: Date(), imageData: nil, isPinned: pinned)
}

struct ClipboardPinsTests {
    @Test func pinnedItemsAreNotEvictedOrDuplicated() {
        let pinned = item("ssh me@host", pinned: true)
        var items = [pinned]
        for index in 0..<5 { items = ClipboardHistory.inserting(item("copy \(index)"), into: items, limit: 3) }
        #expect(items.filter { !$0.isPinned }.map(\.text) == ["copy 4", "copy 3", "copy 2"])
        #expect(items.contains(pinned))
        // Copying the pinned text again leaves the list alone.
        #expect(ClipboardHistory.inserting(item("ssh me@host"), into: items, limit: 3) == items)
    }

    @Test func visibleListsPinnedFirstAndFilters() {
        let items = [item("hello world", app: "Notes"), item("git push", app: "Terminal", pinned: true), item("lunch?", app: "Messages")]
        #expect(ClipboardHistory.visible(items, query: "").map(\.text) == ["git push", "hello world", "lunch?"])
        #expect(ClipboardHistory.visible(items, query: "terminal").map(\.text) == ["git push"])
        #expect(ClipboardHistory.visible(items, query: "  WORLD ").map(\.text) == ["hello world"])
    }

    @Test func pinSurvivesEncoding() throws {
        let data = try JSONEncoder().encode([item("a", pinned: true), item("b")])
        let decoded = try JSONDecoder().decode([ClipboardItem].self, from: data)
        #expect(decoded.map(\.isPinned) == [true, false])
    }
}

struct DropZoneTests {
    private func urls(_ names: String...) -> [URL] { names.map { URL(fileURLWithPath: "/tmp/\($0)") } }

    @Test func zonesDependOnTheFiles() {
        #expect(DropZone.zones(for: urls("a.png", "b.HEIC"), hasPromises: false) == [.keepOnShelf, .airDrop, .zip, .toJPEG])
        #expect(DropZone.zones(for: urls("clip.mov"), hasPromises: false) == [.keepOnShelf, .airDrop, .zip, .compressVideo])
        #expect(DropZone.zones(for: urls("a.png", "notes.txt"), hasPromises: false) == [.keepOnShelf, .airDrop, .zip])
        #expect(DropZone.zones(for: [], hasPromises: true) == [.keepOnShelf, .airDrop])
    }

    @Test func zoneUnderThePointer() {
        let zones: [DropZone] = [.keepOnShelf, .airDrop, .zip, .toJPEG]
        #expect(DropZone.zone(atX: 10, width: 400, in: zones) == .keepOnShelf)
        #expect(DropZone.zone(atX: 210, width: 400, in: zones) == .zip)
        #expect(DropZone.zone(atX: 450, width: 400, in: zones) == .toJPEG)
        #expect(DropZone.zone(atX: -5, width: 400, in: [.keepOnShelf, .airDrop]) == .keepOnShelf)
    }
}

struct LyricsTests {
    @Test func parsesLRC() {
        let lines = Lyrics.parseLRC("[ar:Someone]\n[00:12.30]First line\n[00:05.00][01:02.5]Chorus\n[00:20.00]\nnot a lyric")
        #expect(lines.map(\.text) == ["Chorus", "First line", "", "Chorus"])
        #expect(lines.map(\.time) == [5, 12.3, 20, 62.5])
    }

    @Test func currentLine() {
        let lyrics = Lyrics(synced: Lyrics.parseLRC("[00:05.00]a\n[00:10.00]b\n[00:15.00]c"))
        #expect(lyrics.currentIndex(at: 2) == nil)
        #expect(lyrics.currentIndex(at: 5) == 0)
        #expect(lyrics.currentIndex(at: 12) == 1)
        #expect(lyrics.currentIndex(at: 99) == 2)
    }

    @Test func karaokeWindowAndLineProgress() {
        let lyrics = Lyrics(synced: Lyrics.parseLRC("[00:05.00]a\n[00:10.00]b\n[00:15.00]c\n[00:20.00]d"))
        #expect(lyrics.window(at: 2) == .init(previous: nil, current: nil, upcoming: [0, 1]))
        #expect(lyrics.window(at: 6) == .init(previous: nil, current: 0, upcoming: [1, 2]))
        #expect(lyrics.window(at: 12) == .init(previous: 0, current: 1, upcoming: [2, 3]))
        #expect(lyrics.window(at: 99) == .init(previous: 2, current: 3, upcoming: []))
        #expect(Lyrics(plain: "x").window(at: 3) == .init(previous: nil, current: nil, upcoming: []))

        #expect(lyrics.lineProgress(at: 2, duration: 30) == 0)
        #expect(lyrics.lineProgress(at: 12.5, duration: 30) == 0.5)
        // The last line runs to the end of the song, or five seconds when the length is unknown.
        #expect(lyrics.lineProgress(at: 25, duration: 30) == 0.5)
        #expect(lyrics.lineProgress(at: 22.5, duration: nil) == 0.5)
        #expect(lyrics.lineProgress(at: 99, duration: 30) == 1)
    }

    @Test func whenALineStarts() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var song = NowPlaying(bundleID: MediaSourceKind.spotifyBundleID, title: "Song", elapsed: 10, timestamp: t0, isPlaying: true)
        #expect(song.date(reaching: 15) == t0.addingTimeInterval(5))
        #expect(song.date(reaching: 5) == nil)
        song.playbackRate = 2
        #expect(song.date(reaching: 20) == t0.addingTimeInterval(5))
        song.isPlaying = false
        #expect(song.date(reaching: 15) == nil)
    }

    @Test func picksTheBestSearchResult() {
        let body = #"[{"duration":300,"syncedLyrics":"[00:01.00]wrong length","plainLyrics":"x"},{"duration":231,"syncedLyrics":null,"plainLyrics":"plain only"},{"duration":232,"syncedLyrics":"[00:01.00]right","plainLyrics":"right"}]"#
        let lyrics = LyricsParser.lyrics(fromSearch: Data(body.utf8), duration: 233)
        #expect(lyrics?.synced?.first?.text == "right")
        #expect(LyricsParser.lyrics(fromRecord: Data(#"{"instrumental":true}"#.utf8))?.isInstrumental == true)
        #expect(LyricsParser.lyrics(fromRecord: Data(#"{"syncedLyrics":"","plainLyrics":"  "}"#.utf8)) == nil)
    }
}
