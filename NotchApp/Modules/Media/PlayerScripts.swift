import AppKit
import os

/// AppleScript access to Spotify and Music: transport and state for the fallback tier,
/// artwork when the adapter is unavailable, and Music's "Up next" queue.
///
/// Scripts only ever target players that are already running (`tell application id …` would
/// otherwise launch them), run off the main thread on one serial queue, and carry a timeout.
/// The first use per player triggers macOS's Automation prompt (NSAppleEventsUsageDescription).
enum PlayerScripts {
    enum Transport {
        case play, pause, playPause, next, previous
        case seek(TimeInterval)

        var statement: String {
            switch self {
            case .play: "play"
            case .pause: "pause"
            case .playPause: "playpause"
            case .next: "next track"
            case .previous: "previous track"
            case .seek(let seconds): "set player position to \(max(0, seconds))"
            }
        }
    }

    /// Field/record separators for script output (titles can contain tabs and newlines).
    private static let unitSeparator = "\u{1F}"
    private static let recordSeparator = "\u{1E}"

    private static let queue = DispatchQueue(label: "com.brobertiello.notch.applescript", qos: .userInitiated)
    private static let timeoutSeconds = 3

    static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    static func transport(_ command: Transport, bundleID: String) async {
        _ = await run("tell application id \"\(bundleID)\" to \(command.statement)", ifRunning: bundleID)
    }

    /// Current state of Spotify or Music, for seeding the fallback tier.
    static func currentState(bundleID: String) async -> NowPlaying? {
        // Spotify reports duration in ms, Music in seconds.
        let durationScale = bundleID == MediaSourceKind.spotifyBundleID ? "/ 1000" : ""
        let script = """
        tell application id "\(bundleID)"
            if player state is stopped then return ""
            set t to current track
            set us to character id 31
            return (player state as text) & us & (name of t) & us & (artist of t) & us & (album of t) & us & ((duration of t) \(durationScale) as text) & us & (player position as text)
        end tell
        """
        guard let output = await run(script, ifRunning: bundleID)?.stringValue, !output.isEmpty else { return nil }
        let parts = output.components(separatedBy: Self.unitSeparator)
        guard parts.count >= 6, !parts[1].isEmpty else { return nil }
        return NowPlaying(
            bundleID: bundleID,
            title: parts[1],
            artist: parts[2].isEmpty ? nil : parts[2],
            album: parts[3].isEmpty ? nil : parts[3],
            duration: Double(parts[4].replacingOccurrences(of: ",", with: ".")),
            elapsed: Double(parts[5].replacingOccurrences(of: ",", with: ".")),
            timestamp: Date(),
            isPlaying: parts[0] == "playing"
        )
    }

    /// The player's own playhead, in seconds (nil when it isn't playing). The system's now-playing
    /// feed reports Spotify's about a second late; lyrics need it exact.
    static func position(bundleID: String) async -> TimeInterval? {
        let script = "tell application id \"\(bundleID)\" to if player state is playing then return player position as text"
        guard let text = await run(script, ifRunning: bundleID)?.stringValue else { return nil }
        return Double(text.replacingOccurrences(of: ",", with: "."))
    }

    /// Spotify: downloads `artwork url`; Music: reads the artwork's raw data.
    static func artwork(bundleID: String) async -> Data? {
        switch bundleID {
        case MediaSourceKind.spotifyBundleID:
            let script = "tell application id \"\(bundleID)\" to return artwork url of current track"
            guard let string = await run(script, ifRunning: bundleID)?.stringValue,
                  let url = URL(string: string), url.scheme == "https" else { return nil }
            return try? await URLSession.shared.data(from: url).0
        case MediaSourceKind.musicBundleID:
            let script = "tell application id \"\(bundleID)\" to return raw data of artwork 1 of current track"
            return await run(script, ifRunning: bundleID)?.data
        default:
            return nil
        }
    }

    /// Next three tracks of Music's current playlist (Spotify has no scriptable queue).
    static func musicUpNext() async -> [QueueItem] {
        let bundleID = MediaSourceKind.musicBundleID
        let script = """
        tell application id "\(bundleID)"
            set out to ""
            set us to character id 31
            set rs to character id 30
            try
                set pl to current playlist
                set currentID to persistent ID of current track
                -- `index of current track` is relative to the track's own container, so find
                -- the current track's position in the playing playlist instead.
                set idx to index of (first track of pl whose persistent ID is currentID)
                set n to count of tracks of pl
                repeat with i from (idx + 1) to (idx + 3)
                    if i > n then exit repeat
                    set t to track i of pl
                    set out to out & (persistent ID of t) & us & (name of t) & us & (artist of t) & rs
                end repeat
            end try
            return out
        end tell
        """
        guard let output = await run(script, ifRunning: bundleID)?.stringValue else { return [] }
        return output.components(separatedBy: Self.recordSeparator).compactMap { line in
            let parts = line.components(separatedBy: Self.unitSeparator)
            guard parts.count >= 2, !parts[0].isEmpty else { return nil }
            return QueueItem(id: parts[0], title: parts[1], artist: parts.count > 2 && !parts[2].isEmpty ? parts[2] : nil)
        }
    }

    static func musicPlay(persistentID: String) async {
        let bundleID = MediaSourceKind.musicBundleID
        let safeID = persistentID.filter(\.isHexDigit)
        _ = await run("tell application id \"\(bundleID)\" to play (some track of current playlist whose persistent ID is \"\(safeID)\")",
                      ifRunning: bundleID)
    }

    // MARK: Runner

    /// Result of a script, extracted on the script queue (descriptors aren't Sendable).
    struct Result: Sendable {
        let stringValue: String?
        let data: Data?
    }

    /// NSAppleScript runs on one serial background queue rather than the main thread so a slow
    /// player (or an open Automation prompt) never blocks the UI; it is never used concurrently.
    private static func run(_ source: String, ifRunning bundleID: String) async -> Result? {
        // Checked again inside the script: the player may quit while earlier scripts (or a
        // permission prompt) hold the queue, and `tell` would relaunch it.
        let wrapped = """
        if application id "\(bundleID)" is running then
        with timeout of \(timeoutSeconds) seconds
        \(source)
        end timeout
        end if
        """
        return await withCheckedContinuation { continuation in
            queue.async {
                guard isRunning(bundleID) else {
                    continuation.resume(returning: nil)
                    return
                }
                var error: NSDictionary?
                let descriptor = NSAppleScript(source: wrapped)?.executeAndReturnError(&error)
                if let error {
                    Logger.media.error("AppleScript (\(bundleID)) failed: \(error, privacy: .public)")
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: descriptor.map { Result(stringValue: $0.stringValue, data: $0.data) })
            }
        }
    }
}
