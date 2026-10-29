import Foundation
import Observation
import OSLog
import WebKit

/// Filter lists the content blocker can use. Fetched at runtime (never bundled): EasyList and
/// EasyPrivacy are GPL-3.0 / CC BY-SA 3.0, the URLhaus list is CC0.
enum FilterList: String, CaseIterable, Codable, Sendable {
    case easyList, easyPrivacy, malware

    var title: String {
        switch self {
        case .easyList: "EasyList"
        case .easyPrivacy: "EasyPrivacy"
        case .malware: "URLhaus Malware"
        }
    }

    var summary: String {
        switch self {
        case .easyList: "Ads"
        case .easyPrivacy: "Trackers"
        case .malware: "Malware sites"
        }
    }

    var url: URL {
        switch self {
        case .easyList: URL(string: "https://easylist.to/easylist/easylist.txt")!
        case .easyPrivacy: URL(string: "https://easylist.to/easylist/easyprivacy.txt")!
        case .malware: URL(string: "https://malware-filter.gitlab.io/malware-filter/urlhaus-filter-agh-online.txt")!
        }
    }

    /// Identifier in WebKit's compiled-list store.
    var storeID: String { "notch.filter.\(rawValue)" }
}

/// Native content blocking (SPEC §2.2 Web): filter lists converted to WebKit content-blocker
/// rules and compiled once into WebKit's store, which keeps them across launches. Rules run in
/// WebKit's network process, out of the page's reach. Lists refresh when the browser starts and
/// they're older than `maxAge` — no timers.
@MainActor
@Observable
final class ContentBlocker {
    enum Status: Equatable {
        case idle
        case updating
        case failed(String)
    }

    private(set) var compiled: [FilterList: WKContentRuleList] = [:] {
        didSet { generation += 1 }
    }
    /// Bumped whenever `compiled` changes, so tabs re-add recompiled lists.
    @ObservationIgnored private(set) var generation = 0
    private(set) var status = Status.idle
    private(set) var lastUpdated: Date?
    /// Rules per list at the last update, for Settings.
    private(set) var ruleCounts: [FilterList: Int] = [:]

    /// The compiled set changed; tabs re-apply their rules.
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var started = false

    static let maxAge: TimeInterval = 4 * 24 * 60 * 60

    private enum Keys {
        static let updated = "webFiltersUpdated"
        static let counts = "webFilterRuleCounts"
        static let version = "webFilterConverterVersion"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        lastUpdated = defaults.object(forKey: Keys.updated) as? Date
        if let counts = defaults.dictionary(forKey: Keys.counts) as? [String: Int] {
            ruleCounts = Dictionary(uniqueKeysWithValues: counts.compactMap { key, value in
                FilterList(rawValue: key).map { ($0, value) }
            })
        }
    }

    var isStale: Bool {
        guard let lastUpdated, defaults.integer(forKey: Keys.version) == FilterListConverter.version else { return true }
        return Date().timeIntervalSince(lastUpdated) > Self.maxAge
    }

    /// Loads the compiled lists, then refreshes them if they're old.
    func start() {
        guard !started else { return }
        started = true
        task = Task { [weak self] in
            await self?.loadCompiled()
            guard let self, !Task.isCancelled else { return }
            if isStale || compiled.count < FilterList.allCases.count { await update() }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        started = false
        compiled = [:]
        if status == .updating { status = .idle }
    }

    /// Downloads, converts and compiles every list. A list that fails keeps its previous version.
    func updateNow() {
        guard status != .updating else { return }
        task?.cancel()
        task = Task { [weak self] in await self?.update() }
    }

    private func loadCompiled() async {
        guard let store = WKContentRuleListStore.default() else { return }
        var found: [FilterList: WKContentRuleList] = [:]
        for list in FilterList.allCases {
            if let ruleList = try? await store.contentRuleList(forIdentifier: list.storeID) { found[list] = ruleList }
        }
        guard !Task.isCancelled else { return }
        compiled = found
        onChange?()
    }

    private func update() async {
        guard let store = WKContentRuleListStore.default() else { return }
        status = .updating
        var failures: [String] = []
        var counts = ruleCounts
        for list in FilterList.allCases {
            guard !Task.isCancelled else { return }
            do {
                let json = try await Self.download(list)
                counts[list] = json.count
                if let ruleList = try await store.compileContentRuleList(forIdentifier: list.storeID,
                                                                         encodedContentRuleList: json.text) {
                    compiled[list] = ruleList
                    onChange?()
                }
            } catch {
                Logger.app.error("filter list \(list.rawValue, privacy: .public): \(String(describing: error), privacy: .public)")
                failures.append(list.title)
            }
        }
        guard !Task.isCancelled else { return }
        ruleCounts = counts
        defaults.set(Dictionary(uniqueKeysWithValues: counts.map { ($0.key.rawValue, $0.value) }), forKey: Keys.counts)
        if failures.count < FilterList.allCases.count {
            lastUpdated = Date()
            defaults.set(lastUpdated, forKey: Keys.updated)
            defaults.set(FilterListConverter.version, forKey: Keys.version)
        }
        status = failures.isEmpty ? .idle : .failed("Couldn't update \(failures.joined(separator: ", ")).")
    }

    private struct ConvertedList: Sendable {
        var text: String
        var count: Int
    }

    private enum DownloadError: Error { case badResponse, notAFilterList }

    /// Fetch and convert off the main actor (the big lists take a second or two to convert).
    private nonisolated static func download(_ list: FilterList) async throws -> ConvertedList {
        var request = URLRequest(url: list.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("text/plain", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw DownloadError.badResponse }
        let text = String(decoding: data, as: UTF8.self)
        // A captive portal or error page must not be compiled as an empty list.
        guard text.hasPrefix("[Adblock") || text.hasPrefix("!") else { throw DownloadError.notAFilterList }
        let result = FilterListConverter.convert(text)
        return ConvertedList(text: try FilterListConverter.json(result.rules), count: result.rules.count)
    }
}
