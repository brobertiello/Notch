import AppKit
import Foundation
import Testing
@testable import Notch

/// Spec: trackpad swipes over the notch; Agents' finished-while-away summary, tool-call tail
/// and final-reply excerpt; Shelf pinning, conversions and their file names.

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

// MARK: - Swipes

struct SwipeTrackerTests {
    private func gesture(_ deltas: [(CGFloat, CGFloat)], natural: Bool = true, threshold: CGFloat = 28) -> [SwipeDirection] {
        var tracker = SwipeTracker(threshold: threshold)
        var fired: [SwipeDirection] = []
        for (index, delta) in deltas.enumerated() {
            if let direction = tracker.feed(began: index == 0, ended: index == deltas.count - 1, momentum: false,
                                            deltaX: delta.0, deltaY: delta.1, invertedFromDevice: natural) {
                fired.append(direction)
            }
        }
        return fired
    }

    @Test func naturalScrollingFollowsTheFingers() {
        #expect(gesture([(0, 10), (0, 10), (0, 10)]) == [.down])
        #expect(gesture([(0, -15), (0, -15)]) == [.up])
        #expect(gesture([(15, 1), (15, 1)]) == [.right])
        #expect(gesture([(-15, 0), (-15, 0)]) == [.left])
    }

    @Test func classicScrollingIsFlipped() {
        #expect(gesture([(0, -15), (0, -15)], natural: false) == [.down])
        #expect(gesture([(15, 0), (15, 0)], natural: false) == [.left])
    }

    @Test func shortMovesDoNothingAndAGestureFiresOnce() {
        #expect(gesture([(0, 5), (0, 5)]).isEmpty)
        #expect(gesture([(0, 20), (0, 20), (0, 20), (0, 20)]) == [.down])
    }

    @Test func theDominantAxisWins() {
        #expect(gesture([(10, 20), (10, 20)]) == [.down])
        #expect(gesture([(25, 10), (25, 10)]) == [.right])
    }

    @Test func momentumIsIgnoredAndANewGestureStartsFresh() {
        var tracker = SwipeTracker(threshold: 28)
        #expect(tracker.feed(began: true, ended: false, momentum: false, deltaX: 0, deltaY: 20, invertedFromDevice: true) == nil)
        #expect(tracker.feed(began: false, ended: true, momentum: false, deltaX: 0, deltaY: 0, invertedFromDevice: true) == nil)
        #expect(tracker.feed(began: false, ended: false, momentum: true, deltaX: 0, deltaY: 90, invertedFromDevice: true) == nil)
        #expect(tracker.feed(began: true, ended: false, momentum: false, deltaX: 0, deltaY: 20, invertedFromDevice: true) == nil)
        #expect(tracker.feed(began: false, ended: false, momentum: false, deltaX: 0, deltaY: 10, invertedFromDevice: true) == .down)
    }
}

// MARK: - Agents

private func hook(_ name: HookEvent.Name, session: String = "s1", tool: String? = nil, summary: String? = nil,
                  time: TimeInterval = 0, transcript: String? = nil) -> HookEvent {
    HookEvent(name: name, sessionID: session, cwd: "/Users/me/api", toolName: tool, toolSummary: summary, message: nil,
              notificationType: nil, permissionSuggestions: nil, receivedAt: t0.addingTimeInterval(time), claudePID: nil,
              termProgram: nil, transcriptPath: transcript)
}

@MainActor
struct AgentAdditionsTests {
    @Test func toolCallsCarryTheirToolAndDetail() throws {
        let session = try #require([hook(.userPromptSubmit), hook(.preToolUse, tool: "Bash", summary: "swift test", time: 2)]
            .reduce(nil) { AgentStore.reduce($0, $1, host: nil) })
        let latest = try #require(session.recent.first)
        #expect(latest.tool == "Bash")
        #expect(latest.detail == "swift test")
        #expect(latest.text == "Running swift test")
        #expect(session.recent.dropFirst().first?.tool == nil)
        #expect(session.turnStartedAt == t0)
    }

    @Test func turnsEndingWhileAwayAreSummarized() throws {
        let store = AgentStore(now: { t0 })
        store.apply(hook(.userPromptSubmit), host: nil)
        store.apply(hook(.preToolUse, tool: "Edit", summary: "Sources/A.swift", time: 1), host: nil)
        store.apply(hook(.stop, time: 90), host: nil)
        let task = try #require(store.finishedWhileAway.first)
        #expect(task.sessionName == "api")
        #expect(task.summary == "Done · 1 file")
        #expect(task.duration == 90)
        #expect(!task.failed)
        // A second turn of the same session replaces its entry.
        store.apply(hook(.userPromptSubmit, time: 100), host: nil)
        store.apply(hook(.stopFailure, time: 110), host: nil)
        #expect(store.finishedWhileAway.count == 1)
        #expect(store.finishedWhileAway.first?.failed == true)
    }

    @Test func turnsEndingOnScreenAreNotAndLeavingClearsTheSummary() {
        let store = AgentStore(now: { t0 })
        store.pageAppeared()
        store.apply(hook(.userPromptSubmit), host: nil)
        store.apply(hook(.stop, time: 5), host: nil)
        #expect(store.finishedWhileAway.isEmpty)
        store.pageDisappeared()
        store.apply(hook(.userPromptSubmit, session: "s2", time: 6), host: nil)
        store.apply(hook(.stop, session: "s2", time: 8), host: nil)
        #expect(store.finishedWhileAway.count == 1)
        store.pageAppeared()
        store.pageDisappeared()
        #expect(store.finishedWhileAway.isEmpty)
    }

    @Test func lastAssistantTextReadsTheFinalReply() {
        let tail = """
        ial":true}
        {"type":"assistant","message":{"content":[{"type":"text","text":"Earlier reply"}]}}
        {"type":"assistant","isSidechain":true,"message":{"content":[{"type":"text","text":"Subagent chatter"}]}}
        {"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash"}]}}
        {"type":"assistant","message":{"content":[{"type":"text","text":"All tests pass.\\n\\nFixed the clock."}]}}
        {"type":"user","message":{"content":"thanks"}}
        """
        #expect(HookDecoding.lastAssistantText(transcriptTail: Data(tail.utf8)) == "All tests pass. Fixed the clock.")
        #expect(HookDecoding.lastAssistantText(transcriptTail: Data("{\"type\":\"user\"}".utf8)) == nil)
        let long = #"{"type":"assistant","message":{"content":[{"type":"text","text":"\#(String(repeating: "a", count: 300))"}]}}"#
        #expect(HookDecoding.lastAssistantText(transcriptTail: Data(long.utf8), limit: 10)?.count == 10)
    }

    @Test func finishedDetailShowsDurationAndTime() {
        let task = FinishedTask(id: UUID(), sessionID: "s", sessionName: "api", summary: "Done", failed: false,
                                finishedAt: t0, duration: 125, message: nil)
        #expect(AgentText.finishedDetail(task).hasPrefix("2m · "))
        #expect(AgentText.toolSymbol("Bash") == "terminal")
        #expect(AgentText.toolSymbol("mcp__github__issue") == "puzzlepiece.extension")
    }
}

// MARK: - Shelf

struct ShelfAdditionsTests {
    @Test func pinnedItemsNeverExpire() {
        var pinned = ShelfItem(id: UUID(), fileName: "keep.pdf", addedAt: t0, byteSize: 1, isDirectory: false)
        pinned.isPinned = true
        let loose = ShelfItem(id: UUID(), fileName: "temp.pdf", addedAt: t0, byteSize: 1, isDirectory: false)
        let (kept, expired) = ShelfStore.partitionExpired([pinned, loose], lifetime: 60, now: t0.addingTimeInterval(3600))
        #expect(kept.map(\.id) == [pinned.id])
        #expect(expired.map(\.id) == [loose.id])
    }

    @Test func indexesFromBeforePinningStillLoad() throws {
        let json = #"[{"id":"6E6F7463-0000-0000-0000-000000000001","fileName":"a.png","addedAt":1800000000,"byteSize":3,"isDirectory":false}]"#
        let items = try JSONDecoder.shelf.decode([ShelfItem].self, from: Data(json.utf8))
        #expect(items.first?.isPinned == false)
        var pinned = try #require(items.first)
        pinned.isPinned = true
        let round = try JSONDecoder.shelf.decode([ShelfItem].self, from: JSONEncoder.shelf.encode([pinned]))
        #expect(round.first?.isPinned == true)
    }

    @Test func resizeTargets() {
        let size = CGSize(width: 4000, height: 3000)
        #expect(ShelfResize.scale(0.5).longestSide(for: size) == 2000)
        #expect(ShelfResize.longestSide(1024).longestSide(for: size) == 1024)
        #expect(ShelfResize.longestSide(2048).longestSide(for: CGSize(width: 800, height: 600)) == nil)
        #expect(ShelfResize.scale(0.25).label == "25%")
        #expect(ShelfResize.longestSide(1024).suffix == "1024px")
    }

    @Test func outputNames() {
        #expect(ShelfConversions.outputName(for: "photo.heic", extension: "jpg") == "photo.jpg")
        #expect(ShelfConversions.outputName(for: "photo.png", extension: "png", suffix: "50%") == "photo 50%.png")
        #expect(ShelfConversions.outputName(for: "Folder", extension: "zip") == "Folder.zip")
    }

    @Test func imageFormatsFromNames() {
        #expect(ShelfImageFormat(fileName: "a.JPG") == .jpeg)
        #expect(ShelfImageFormat(fileName: "a.heic") == .heic)
        #expect(ShelfImageFormat(fileName: "a.gif") == nil)
        #expect(ShelfImageFormat.jpeg.fileExtension == "jpg")
    }

    @Test func convertsAndResizesARealImage() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ShelfConvert-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("square.png")
        let image = NSImage(size: NSSize(width: 400, height: 200), flipped: false) { rect in
            NSColor.systemOrange.setFill()
            rect.fill()
            return true
        }
        let rep = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        try #require(rep.representation(using: .png, properties: [:])).write(to: source)

        let jpeg = try ShelfConversions.convertImage(source, to: .jpeg)
        #expect(jpeg.lastPathComponent == "square.jpg")
        #expect(NSImage(contentsOf: jpeg) != nil)
        let half = try ShelfConversions.convertImage(source, to: .png, resize: .scale(0.5))
        let halfRep = try #require(NSImage(contentsOf: half)?.representations.first)
        #expect(max(halfRep.pixelsWide, halfRep.pixelsHigh) == max(rep.pixelsWide, rep.pixelsHigh) / 2)
        #expect(throws: ShelfConversionError.self) { try ShelfConversions.convertImage(source, to: .png, resize: .longestSide(4096)) }
    }
}
