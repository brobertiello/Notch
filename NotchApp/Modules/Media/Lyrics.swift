import CryptoKit
import Foundation
import Observation
import os

/// A song's lyrics: time-synced lines when LRCLIB has them, else plain text.
struct Lyrics: Codable, Equatable, Sendable {
    struct Line: Codable, Equatable, Sendable {
        var time: TimeInterval
        var text: String
    }

    var synced: [Line]?
    var plain: String?
    var isInstrumental = false

    /// The line being sung at `time` (the last one that has started).
    func currentIndex(at time: TimeInterval) -> Int? {
        guard let synced, let first = synced.first, time >= first.time else { return nil }
        var low = 0, high = synced.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if synced[mid].time <= time { low = mid } else { high = mid - 1 }
        }
        return low
    }

    /// What the lyrics card shows: the line just sung, the one being sung and the next two.
    /// Before the first line starts there is no current line.
    struct Window: Equatable {
        var previous: Int?
        var current: Int?
        var upcoming: [Int]
    }

    func window(at time: TimeInterval) -> Window {
        guard let synced, !synced.isEmpty else { return Window(previous: nil, current: nil, upcoming: []) }
        guard let current = currentIndex(at: time) else {
            return Window(previous: nil, current: nil, upcoming: Array(0..<min(2, synced.count)))
        }
        return Window(previous: current > 0 ? current - 1 : nil, current: current,
                      upcoming: Array((current + 1)..<min(current + 3, synced.count)))
    }

    /// How far through the current line `time` is, 0…1: a line lasts until the next one starts
    /// (the last one until the song ends, or `lastLineLength` when the length isn't known).
    func lineProgress(at time: TimeInterval, duration: TimeInterval?, lastLineLength: TimeInterval = 5) -> Double {
        guard let synced, let index = currentIndex(at: time) else { return 0 }
        let start = synced[index].time
        let end = index + 1 < synced.count ? synced[index + 1].time : max(duration ?? 0, start + lastLineLength)
        guard end > start else { return 1 }
        return min(1, max(0, (time - start) / (end - start)))
    }

    /// LRC text → lines in time order. A line may carry several stamps (`[00:12.30][01:40.00]chorus`);
    /// metadata tags (`[ar:…]`) and malformed lines are skipped. Pure — tested.
    static func parseLRC(_ text: String) -> [Line] {
        var lines: [Line] = []
        let stamp = /\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]/
        for raw in text.split(whereSeparator: \.isNewline) {
            var rest = Substring(raw)
            var times: [TimeInterval] = []
            while let match = rest.prefixMatch(of: stamp) {
                let fraction = match.3.map { Double("0." + $0) ?? 0 } ?? 0
                times.append((Double(match.1) ?? 0) * 60 + (Double(match.2) ?? 0) + fraction)
                rest = rest[match.range.upperBound...]
            }
            let lyric = rest.trimmingCharacters(in: .whitespaces)
            lines += times.map { Line(time: $0, text: lyric) }
        }
        return lines.sorted { $0.time < $1.time }
    }
}

/// Looks lyrics up on LRCLIB (lrclib.net — free, open, no account), only while the Lyrics view is
/// showing, and caches them in Application Support so a song is looked up once. Sends the title,
/// artist, album and length of the song; nothing else.
@MainActor
@Observable
final class LyricsService {
    enum State: Equatable {
        case idle, loading, found(Lyrics), notFound, failed
    }

    private(set) var state: State = .idle
    @ObservationIgnored private var currentKey: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var memory: [String: Lyrics?] = [:]
    @ObservationIgnored private let directory: URL

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("Notch/lyrics", isDirectory: true)) {
        self.directory = directory
    }

    /// Shows the lyrics for this song, fetching them if they aren't cached.
    func load(_ song: NowPlaying) {
        let key = song.trackKey
        guard key != currentKey else { return }
        currentKey = key
        task?.cancel()
        if let cached = memory[key] ?? readDisk(key) {
            memory[key] = cached
            state = cached.map(State.found) ?? .notFound
            return
        }
        state = .loading
        let query = Query(title: song.title, artist: song.artist, album: song.album, duration: song.duration)
        task = Task { [weak self] in
            let result = await Self.fetch(query)
            guard let self, !Task.isCancelled, currentKey == key else { return }
            switch result {
            case .found(let lyrics):
                memory[key] = lyrics
                writeDisk(key, lyrics)
                state = .found(lyrics)
            case .notFound:
                memory[key] = .some(nil)
                writeDisk(key, nil)
                state = .notFound
            case .failed:
                state = .failed
            }
        }
    }

    /// The view went away: nothing more is fetched.
    func stop() {
        task?.cancel()
        task = nil
        currentKey = nil
    }

    // MARK: LRCLIB

    struct Query: Sendable {
        var title: String
        var artist: String?
        var album: String?
        var duration: TimeInterval?
    }

    private enum Result: Sendable { case found(Lyrics), notFound, failed }

    nonisolated private static func fetch(_ query: Query) async -> Result {
        guard let artist = query.artist, !artist.isEmpty else { return .notFound }
        var exact = URLComponents(string: "https://lrclib.net/api/get")!
        exact.queryItems = [URLQueryItem(name: "track_name", value: query.title), URLQueryItem(name: "artist_name", value: artist)]
            + (query.album.map { [URLQueryItem(name: "album_name", value: $0)] } ?? [])
            + (query.duration.map { [URLQueryItem(name: "duration", value: String(Int($0.rounded())))] } ?? [])
        switch await request(exact.url!) {
        case .success(let data?):
            if let lyrics = LyricsParser.lyrics(fromRecord: data) { return .found(lyrics) }
        case .success(nil): break
        case .failure: return .failed
        }
        // No exact match (album or length differ): the best search result.
        var search = URLComponents(string: "https://lrclib.net/api/search")!
        search.queryItems = [URLQueryItem(name: "track_name", value: query.title), URLQueryItem(name: "artist_name", value: artist)]
        switch await request(search.url!) {
        case .success(let data?): return LyricsParser.lyrics(fromSearch: data, duration: query.duration).map(Result.found) ?? .notFound
        case .success(nil): return .notFound
        case .failure: return .failed
        }
    }

    /// The body, nil for 404, or failure.
    nonisolated private static func request(_ url: URL) async -> Swift.Result<Data?, Error> {
        var request = URLRequest(url: url, timeoutInterval: 10)
        // LRCLIB asks clients to identify themselves.
        request.setValue("Notch (personal macOS notch app)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 404 { return .success(nil) }
            guard status == 200 else { return .failure(URLError(.badServerResponse)) }
            return .success(data)
        } catch {
            return .failure(error)
        }
    }

    // MARK: Cache

    private func fileURL(_ key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(digest.prefix(32)).json")
    }

    /// nil = not cached; .some(nil) = cached as "no lyrics".
    private func readDisk(_ key: String) -> Lyrics?? {
        guard let data = try? Data(contentsOf: fileURL(key)) else { return nil }
        return .some(try? JSONDecoder().decode(Lyrics.self, from: data))
    }

    private func writeDisk(_ key: String, _ lyrics: Lyrics?) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try lyrics.map { try JSONEncoder().encode($0) } ?? Data("null".utf8)
            try data.write(to: fileURL(key), options: .atomic)
        } catch {
            Logger.media.error("Caching lyrics failed: \(error.localizedDescription)")
        }
    }
}

/// LRCLIB records → `Lyrics`. Pure — tested.
enum LyricsParser {
    /// One record: `{"syncedLyrics": "[00:12.30] …", "plainLyrics": "…", "instrumental": false, "duration": 233}`.
    static func lyrics(fromRecord data: Data) -> Lyrics? {
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: data) else { return nil }
        return lyrics(from: json)
    }

    /// Search results: the first with lyrics, preferring synced ones within 3 s of the song's length.
    static func lyrics(fromSearch data: Data, duration: TimeInterval?) -> Lyrics? {
        guard case .array(let records)? = try? JSONDecoder().decode(JSONValue.self, from: data) else { return nil }
        func closeInLength(_ record: JSONValue) -> Bool {
            guard let duration, case .number(let length)? = record["duration"] else { return true }
            return abs(length - duration) <= 3
        }
        let candidates = records.filter(closeInLength) + records.filter { !closeInLength($0) }
        let parsed = candidates.compactMap(lyrics(from:))
        return parsed.first { $0.synced != nil } ?? parsed.first
    }

    private static func lyrics(from record: JSONValue) -> Lyrics? {
        if case .bool(true)? = record["instrumental"] { return Lyrics(synced: nil, plain: nil, isInstrumental: true) }
        let synced = record["syncedLyrics"]?.string.map(Lyrics.parseLRC).flatMap { $0.isEmpty ? nil : $0 }
        let plain = record["plainLyrics"]?.string.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        guard synced != nil || plain != nil else { return nil }
        return Lyrics(synced: synced, plain: plain)
    }
}
