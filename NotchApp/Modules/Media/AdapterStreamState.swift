import Foundation

/// Folds mediaremote-adapter `stream --micros` output into the current `NowPlaying`.
///
/// Each line is `{"type":"data","diff":Bool,"payload":{…}}`. A non-diff payload replaces the
/// state; a diff payload updates keys, and a key set to `null` is removed. Pure — unit-tested.
struct AdapterStreamState {
    private(set) var fields: [String: Any] = [:]
    /// Artwork arrives as ~130 KB of base64 and is repeated in the state on every line;
    /// decode it only when it changes.
    private var artworkBase64: String?
    private var artworkData: Data?

    enum ParseError: Error { case notJSON, unexpectedShape }

    /// Applies one stream line. Returns the resulting `NowPlaying` (nil = nothing playing).
    @discardableResult
    mutating func apply(line: Data) throws -> NowPlaying? {
        guard let object = try? JSONSerialization.jsonObject(with: line) else { throw ParseError.notJSON }
        guard let message = object as? [String: Any],
              let payload = message["payload"] as? [String: Any] else { throw ParseError.unexpectedShape }
        if message["diff"] as? Bool != true { fields = [:] }
        for (key, value) in payload {
            if value is NSNull { fields.removeValue(forKey: key) } else { fields[key] = value }
        }
        let base64 = fields["artworkData"] as? String
        if base64 != artworkBase64 {
            artworkBase64 = base64
            artworkData = base64.flatMap { Data(base64Encoded: $0) }
        }
        return nowPlaying
    }

    /// Output of `get --micros` (a single payload object, or `null`).
    static func nowPlaying(fromGetOutput data: Data) -> NowPlaying? {
        guard let payload = (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) as? [String: Any] else {
            return nil
        }
        return nowPlaying(from: payload)
    }

    var nowPlaying: NowPlaying? {
        var nowPlaying = Self.nowPlaying(from: fields, decodeArtwork: false)
        nowPlaying?.artworkData = artworkData
        return nowPlaying
    }

    static func nowPlaying(from fields: [String: Any], decodeArtwork: Bool = true) -> NowPlaying? {
        guard let bundleID = fields["bundleIdentifier"] as? String,
              let title = fields["title"] as? String, !title.isEmpty,
              let isPlaying = fields["playing"] as? Bool else { return nil }

        func seconds(_ microsKey: String, _ secondsKey: String) -> TimeInterval? {
            if let micros = number(fields[microsKey]) { return micros / 1_000_000 }
            return number(fields[secondsKey])
        }

        var timestamp: Date?
        if let micros = number(fields["timestampEpochMicros"]) {
            timestamp = Date(timeIntervalSince1970: micros / 1_000_000)
        } else if let iso = fields["timestamp"] as? String {
            timestamp = parseISO8601(iso)
        }

        return NowPlaying(
            bundleID: bundleID,
            parentBundleID: fields["parentApplicationBundleIdentifier"] as? String,
            title: title,
            artist: nonEmpty(fields["artist"]),
            album: nonEmpty(fields["album"]),
            duration: seconds("durationMicros", "duration").flatMap { $0 > 0 ? $0 : nil },
            elapsed: seconds("elapsedTimeMicros", "elapsedTime"),
            timestamp: timestamp,
            // A paused player reports a null rate; keep 1 so resuming interpolates correctly.
            playbackRate: number(fields["playbackRate"]).flatMap { $0 > 0 ? $0 : nil } ?? 1,
            isPlaying: isPlaying,
            artworkData: decodeArtwork ? (fields["artworkData"] as? String).flatMap { Data(base64Encoded: $0) } : nil
        )
    }

    /// Accepts timestamps with and without fractional seconds.
    private static func parseISO8601(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: string) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: string)
    }

    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let string = value as? String, !string.isEmpty else { return nil }
        return string
    }
}
