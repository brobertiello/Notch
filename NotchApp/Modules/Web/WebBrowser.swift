import AppKit
import Observation
import SwiftUI
import WebKit

struct Bookmark: Identifiable, Codable, Equatable, Sendable {
    var id: String { url }
    var label: String
    var url: String
}

enum SearchEngine: String, CaseIterable, Codable, Sendable {
    case duckDuckGo, google, bing, kagi

    var label: String {
        switch self {
        case .duckDuckGo: "DuckDuckGo"
        case .google: "Google"
        case .bing: "Bing"
        case .kagi: "Kagi"
        }
    }

    func url(for query: String) -> URL? {
        let base = switch self {
        case .duckDuckGo: "https://duckduckgo.com/"
        case .google: "https://www.google.com/search"
        case .bing: "https://www.bing.com/search"
        case .kagi: "https://kagi.com/search"
        }
        var components = URLComponents(string: base)
        components?.queryItems = [URLQueryItem(name: "q", value: query)]
        // queryItems leaves "+" alone, but search engines read it as a space ("c++" → "c  ").
        let encoded = components?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        components?.percentEncodedQuery = encoded
        return components?.url
    }
}

/// What the address field turns into (SPEC §2.2 Web: plain words → search engine). Pure — tested.
enum WebAddress {
    static func resolve(_ input: String, engine: SearchEngine) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.contains(" ") { return engine.url(for: text) }
        // Explicit scheme.
        if let url = URL(string: text), let scheme = url.scheme?.lowercased(),
           ["http", "https", "file", "about"].contains(scheme), url.host != nil || scheme == "about" || scheme == "file" {
            return url
        }
        // IPv6 literal: [::1]:8080/path
        if text.hasPrefix("["), text.contains("]"), let url = URL(string: "http://" + text), url.host != nil {
            return url
        }
        // localhost, IPv4 and host[:port][/path] whose host looks like a domain.
        let hostPart = text.split(separator: "/", omittingEmptySubsequences: false).first.map(String.init) ?? text
        let hostOnly = hostPart.split(separator: ":", omittingEmptySubsequences: false).first.map(String.init) ?? hostPart
        let local = hostOnly == "localhost" || isIPv4(hostOnly)
        if (local || looksLikeDomain(hostOnly)), let url = URL(string: (local ? "http://" : "https://") + text), url.host != nil {
            return url
        }
        return engine.url(for: text)
    }

    private static func isIPv4(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
    }

    /// "apple.com", "sub.example.co.uk": non-empty labels of letters/digits/hyphens, ending in an
    /// alphabetic TLD of 2+ letters. Rejects "3.14", "a..b", "user@example.com", ".com", "a.".
    private static func looksLikeDomain(_ host: String) -> Bool {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let tld = labels.last, tld.count >= 2, tld.allSatisfy(\.isLetter) else { return false }
        return labels.allSatisfy { label in
            !label.isEmpty && !label.hasPrefix("-") && !label.hasSuffix("-")
                && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        }
    }
}

/// What a "Clear" command removes from the browser's (non-private) website data.
enum WebDataKind: CaseIterable, Sendable {
    case cache, cookies, everything

    var label: String {
        switch self {
        case .cache: "Cache"
        case .cookies: "Cookies"
        case .everything: "All Website Data"
        }
    }

    @MainActor var types: Set<String> {
        switch self {
        case .cache:
            [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache,
             WKWebsiteDataTypeOfflineWebApplicationCache]
        case .cookies:
            [WKWebsiteDataTypeCookies]
        case .everything:
            WKWebsiteDataStore.allWebsiteDataTypes()
        }
    }
}

/// One site's stored data, for Settings › Web.
struct WebDataRecord: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let kinds: [String]
}

/// One browser tab: its own web view and user content controller (so content blocking can
/// follow per-site settings), plus the state the toolbar shows.
@MainActor
@Observable
final class WebTab: Identifiable {
    let id = UUID()
    let isPrivate: Bool
    let webView: WKWebView
    @ObservationIgnored let contentController: WKUserContentController

    private(set) var urlString = ""
    private(set) var title = ""
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isLoading = false
    private(set) var progress = 0.0
    /// The page asked for fullscreen; the Web page hides its toolbar so the page fills the notch.
    var isPageFullscreen = false
    /// The tab's media element, as WebMediaScript last reported it (nil: none).
    private(set) var media: WebMediaState?

    /// Restored tabs load when first shown, so a relaunch doesn't load every tab at once.
    @ObservationIgnored private(set) var pendingURL: URL?
    /// The navigation in flight was started by the user (typed, bookmark, link click, reload,
    /// a followed notice): its redirects pass the redirect guard. Ends when the page finishes
    /// loading, or shortly after it commits for pages that never finish.
    @ObservationIgnored private(set) var isTrusted = false
    @ObservationIgnored private var trustGeneration = 0
    /// Content rule lists on `contentController` (identifiers + blocker generation).
    @ObservationIgnored var appliedRules: [String]?
    @ObservationIgnored var onStateChange: (() -> Void)?
    /// The frame `media` came from (commands go back to it) and when it last started playing.
    @ObservationIgnored private(set) var mediaFrame: WKFrameInfo?
    @ObservationIgnored private(set) var mediaStartedAt: Date?
    /// Now Playing art from the page itself (og:image, touch icon or a snapshot), per page URL.
    @ObservationIgnored var pageArtwork: NSImage?
    @ObservationIgnored var pageArtworkKey: String?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    private static let trustAfterCommit: Duration = .seconds(5)

    init(webView: WKWebView, contentController: WKUserContentController, isPrivate: Bool, pendingURL: URL? = nil) {
        self.webView = webView
        self.contentController = contentController
        self.isPrivate = isPrivate
        self.pendingURL = pendingURL
        urlString = pendingURL?.absoluteString ?? ""
        observe()
    }

    /// The page's URL, or the one it will load when shown.
    var url: URL? { webView.url ?? pendingURL }
    var isBlank: Bool { urlString.isEmpty }
    var site: String? { WebSite.key(for: url) }

    var displayTitle: String {
        if !title.isEmpty { return title }
        return url?.host() ?? (isPrivate ? "Private Tab" : "New Tab")
    }

    func load(_ url: URL) {
        pendingURL = nil
        grantTrust()
        webView.load(URLRequest(url: url))
    }

    func loadPendingIfNeeded() {
        if let pendingURL, webView.url == nil { load(pendingURL) }
    }

    func grantTrust() {
        isTrusted = true
        trustGeneration += 1
    }

    func endTrust() { isTrusted = false }

    func setMedia(_ state: WebMediaState?, frame: WKFrameInfo?) {
        if state?.isPlaying == true, media?.isPlaying != true { mediaStartedAt = Date() }
        media = state
        mediaFrame = state == nil ? nil : frame
    }

    func didCommit() {
        isPageFullscreen = false
        setMedia(nil, frame: nil)
        guard isTrusted else { return }
        let generation = trustGeneration
        Task { [weak self] in
            try? await Task.sleep(for: Self.trustAfterCommit)
            guard let self, generation == trustGeneration else { return }
            isTrusted = false
        }
    }

    func tearDown() {
        observations = []
        webView.stopLoading()
        webView.removeFromSuperview()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
    }

    private func observe() {
        func watch<Value>(_ keyPath: KeyPath<WKWebView, Value>) -> NSKeyValueObservation {
            webView.observe(keyPath, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.syncState() }
            }
        }
        observations = [watch(\.url), watch(\.title), watch(\.canGoBack), watch(\.canGoForward), watch(\.isLoading),
                        watch(\.estimatedProgress)]
    }

    private func syncState() {
        if let url = webView.url {
            urlString = url.absoluteString
        } else if pendingURL == nil {
            urlString = ""
        }
        title = webView.title ?? ""
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        isLoading = webView.isLoading
        progress = webView.estimatedProgress
        onStateChange?()
    }
}

/// Script messages without the content controller keeping the browser alive.
@MainActor
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

/// The Web tab's long-lived browser (SPEC §2.2 Web): tabs, private tabs, bookmarks and the
/// protections — pop-up blocking, the redirect guard, native content blocking, per-site
/// settings. Logins persist in a named website data store; private tabs share a throwaway one
/// that's dropped with the last private tab. Web views the page isn't showing are parked in a
/// hidden off-screen window instead of being destroyed, so pages (and their audio) keep running.
/// Disabling the module tears everything down.
@MainActor
@Observable
final class WebBrowser: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private(set) var tabs: [WebTab] = []
    private(set) var selectedTabID: UUID?
    /// The latest blocked pop-up or redirect (shown as a toast while its tab is on screen).
    private(set) var notice: WebNotice?
    /// Closed (non-private) tabs' pages, newest last.
    private(set) var recentlyClosed: [URL] = []

    var searchEngine: SearchEngine {
        didSet { defaults.set(searchEngine.rawValue, forKey: Keys.engine) }
    }
    var bookmarks: [Bookmark] {
        didSet { if let data = try? JSONEncoder().encode(bookmarks) { defaults.set(data, forKey: Keys.bookmarks) } }
    }
    /// The tab strip under the toolbar (shown while two or more tabs are open); off gives the page
    /// that row too, with tabs still in the tabs menu.
    var showsTabBar: Bool {
        didSet { defaults.set(showsTabBar, forKey: Keys.showsTabBar) }
    }
    var protections: WebProtections {
        didSet {
            if let data = try? JSONEncoder().encode(protections) { defaults.set(data, forKey: Keys.protections) }
            applyRulesToAllTabs()
        }
    }
    /// Per-site exceptions, keyed by `WebSite.key`.
    private(set) var siteSettings: [String: WebSiteSettings] {
        didSet { if let data = try? JSONEncoder().encode(siteSettings) { defaults.set(data, forKey: Keys.siteSettings) } }
    }

    let contentBlocker: ContentBlocker
    /// Shared with the Media module: what's playing here and the controls MediaRemote lacks.
    let playback: InAppPlayback
    /// Downloads to the Shelf (asked about first; installers refused).
    let downloads = WebDownloads()
    /// Blocked pop-ups and redirects this session, newest first (the shield menu's log).
    private(set) var blockedLog: [WebNotice] = []

    static let defaultBookmarks = [
        Bookmark(label: "Apple Docs", url: "https://developer.apple.com/documentation/appkit/nspanel"),
        Bookmark(label: "GitHub", url: "https://github.com/notifications"),
        Bookmark(label: "Hacker News", url: "https://news.ycombinator.com"),
        Bookmark(label: "Weather", url: "https://forecast.weather.gov/MapClick.php?lat=37.3230&lon=-122.0322"),
    ]

    @ObservationIgnored private var parkingWindow: NSWindow?
    /// Where the page last sat on screen. The parking window takes that frame, so a parked page
    /// keeps its layout and a video leaving Picture in Picture flies back up under the notch.
    @ObservationIgnored private var viewportFrame: NSRect?
    /// The page's container currently showing the selected tab (nil = everything parked).
    @ObservationIgnored private weak var host: NSView?
    @ObservationIgnored private var persistentStore: WKWebsiteDataStore?
    @ObservationIgnored private var privateStore: WKWebsiteDataStore?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored let nowPlaying = WebNowPlaying()
    @ObservationIgnored let artworkLoader = WebArtworkLoader()
    /// The tab published to Now Playing.
    @ObservationIgnored var nowPlayingTabID: UUID?
    /// Set while a video returns from Picture in Picture into the notch.
    @ObservationIgnored var pictureInPictureReturn: PictureInPictureReturn?

    private enum Keys {
        static let engine = "webSearchEngine"
        static let bookmarks = "webBookmarks"
        static let lastURL = "webLastURL"
        static let tabs = "webTabs"
        static let selectedTab = "webSelectedTab"
        static let protections = "webProtections"
        static let siteSettings = "webSiteSettings"
        static let showsTabBar = "webShowsTabBar"
    }

    private static let blockedLogLimit = 30

    /// Fixed so cookies and logins survive relaunches.
    private static let dataStoreID = UUID(uuidString: "6E6F7463-6857-6562-0000-000000000001")!
    private static let recentlyClosedLimit = 10
    private static let allowedSchemes: Set<String> = ["http", "https", "about", "blob", "data", "file"]

    init(defaults: UserDefaults = .standard, playback: InAppPlayback = InAppPlayback()) {
        self.defaults = defaults
        self.playback = playback
        searchEngine = defaults.string(forKey: Keys.engine).flatMap(SearchEngine.init(rawValue:)) ?? .duckDuckGo
        bookmarks = defaults.data(forKey: Keys.bookmarks).flatMap { try? JSONDecoder().decode([Bookmark].self, from: $0) }
            ?? Self.defaultBookmarks
        showsTabBar = defaults.object(forKey: Keys.showsTabBar) as? Bool ?? true
        protections = defaults.data(forKey: Keys.protections).flatMap { try? JSONDecoder().decode(WebProtections.self, from: $0) }
            ?? WebProtections()
        siteSettings = defaults.data(forKey: Keys.siteSettings)
            .flatMap { try? JSONDecoder().decode([String: WebSiteSettings].self, from: $0) } ?? [:]
        contentBlocker = ContentBlocker(defaults: defaults)
        super.init()
        playback.controls = self
    }

    // MARK: Selected tab

    var selectedTab: WebTab? { tabs.first { $0.id == selectedTabID } }
    var webView: WKWebView? { selectedTab?.webView }
    var urlString: String { selectedTab?.urlString ?? "" }
    var title: String { selectedTab?.title ?? "" }
    var canGoBack: Bool { selectedTab?.canGoBack ?? false }
    var canGoForward: Bool { selectedTab?.canGoForward ?? false }
    var isLoading: Bool { selectedTab?.isLoading ?? false }
    var isPageFullscreen: Bool { selectedTab?.isPageFullscreen ?? false }
    var hasPrivateTabs: Bool { tabs.contains(where: \.isPrivate) }

    // MARK: Lifecycle

    func start() {
        guard tabs.isEmpty else { return }
        persistentStore = WKWebsiteDataStore(forIdentifier: Self.dataStoreID)
        WebDownloads.cleanStaging()
        contentBlocker.onChange = { [weak self] in self?.applyRulesToAllTabs() }
        contentBlocker.start()

        var urls = defaults.stringArray(forKey: Keys.tabs)
            ?? [defaults.string(forKey: Keys.lastURL) ?? bookmarks.first?.url ?? ""]
        if urls.isEmpty { urls = [""] }
        for text in urls {
            tabs.append(makeTab(isPrivate: false, pendingURL: URL(string: text).flatMap { WebSite.isWeb($0) ? $0 : nil }))
        }
        let index = min(max(defaults.integer(forKey: Keys.selectedTab), 0), tabs.count - 1)
        park()
        select(tabs[index].id)
    }

    func stop() {
        for tab in tabs { tab.tearDown() }
        tabs = []
        selectedTabID = nil
        notice = nil
        noticeTask?.cancel()
        privateStore = nil
        persistentStore = nil
        contentBlocker.stop()
        downloads.stop()
        blockedLog = []
        nowPlayingTabID = nil
        pictureInPictureReturn = nil
        nowPlaying.clear()
        artworkLoader.clear()
        playback.update(nil)
        parkingWindow?.orderOut(nil)
        parkingWindow = nil
    }

    // MARK: Tabs

    @discardableResult
    func newTab(url: URL? = nil, isPrivate: Bool = false, select shouldSelect: Bool = true) -> WebTab {
        let tab = makeTab(isPrivate: isPrivate)
        insert(tab)
        if let url { tab.load(url) }
        if shouldSelect { select(tab.id) } else { saveTabs() }
        return tab
    }

    func select(_ id: UUID) {
        guard let tab = tabs.first(where: { $0.id == id }) else { return }
        selectedTabID = id
        tab.loadPendingIfNeeded()
        if let host { attach(to: host) }
        saveTabs()
    }

    func selectTab(offset: Int) {
        guard let index = tabs.firstIndex(where: { $0.id == selectedTabID }), !tabs.isEmpty else { return }
        select(tabs[(index + offset + tabs.count) % tabs.count].id)
    }

    func closeTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let tab = tabs.remove(at: index)
        if !tab.isPrivate, let url = tab.url, WebSite.isWeb(url) {
            recentlyClosed.append(url)
            recentlyClosed = recentlyClosed.suffix(Self.recentlyClosedLimit)
        }
        tab.tearDown()
        if notice?.tabID == id { dismissNotice() }
        if tab.media != nil { syncNowPlaying() }
        if !hasPrivateTabs { privateStore = nil }
        if tabs.isEmpty {
            newTab()
        } else if selectedTabID == id {
            select(tabs[min(index, tabs.count - 1)].id)
        } else {
            saveTabs()
        }
    }

    func closeOtherTabs(keeping id: UUID) {
        for tab in tabs where tab.id != id { closeTab(tab.id) }
    }

    func closePrivateTabs() {
        for tab in tabs where tab.isPrivate { closeTab(tab.id) }
    }

    func reopenClosedTab() {
        guard let url = recentlyClosed.popLast() else { return }
        newTab(url: url)
    }

    private func insert(_ tab: WebTab) {
        if let index = tabs.firstIndex(where: { $0.id == selectedTabID }) {
            tabs.insert(tab, at: index + 1)
        } else {
            tabs.append(tab)
        }
    }

    private func tab(for webView: WKWebView) -> WebTab? {
        tabs.first { $0.webView === webView }
    }

    /// `configuration`: WebKit's, for a pop-up (keeps `window.opener` working).
    private func makeTab(isPrivate: Bool, configuration: WKWebViewConfiguration? = nil, pendingURL: URL? = nil) -> WebTab {
        let configuration = configuration ?? makeConfiguration(isPrivate: isPrivate)
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 380), configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.setValue(false, forKey: "drawsBackground") // no white flash behind the dark panel
        let tab = WebTab(webView: webView, contentController: configuration.userContentController,
                         isPrivate: isPrivate, pendingURL: pendingURL)
        tab.onStateChange = { [weak self, weak tab] in
            self?.saveTabs()
            if tab?.media != nil { self?.syncNowPlaying() }
        }
        applyRules(to: tab, for: pendingURL)
        if let window = parkingWindow { park(webView, in: window) }
        return tab
    }

    private func makeConfiguration(isPrivate: Bool) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        if isPrivate {
            let store = privateStore ?? .nonPersistent()
            privateStore = store
            configuration.websiteDataStore = store
        } else {
            configuration.websiteDataStore = persistentStore ?? WKWebsiteDataStore(forIdentifier: Self.dataStoreID)
        }
        configuration.mediaTypesRequiringUserActionForPlayback = []
        // Element full screen would move the web view into WebKit's own window, out of the
        // panel and out of reach of parking. WebFullscreen fills the notch instead.
        configuration.preferences.isElementFullscreenEnabled = false
        // Picture in Picture is off by default for apps on macOS; WebKit's SPI turns it on (KVC
        // finds `_setAllowsPictureInPictureMediaPlayback:`).
        if configuration.preferences.responds(to: NSSelectorFromString("_setAllowsPictureInPictureMediaPlayback:")) {
            configuration.preferences.setValue(true, forKey: "allowsPictureInPictureMediaPlayback")
        }
        configuration.preferences.isFraudulentWebsiteWarningEnabled = true
        // Windows opened without a click are dropped by WebKit; clicked ones reach the pop-up policy.
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.upgradeKnownHostsToHTTPS = true
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: WebFullscreen.script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        controller.add(WeakScriptMessageHandler(self), name: WebFullscreen.messageName)
        controller.addUserScript(WKUserScript(source: WebMediaScript.script, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false, in: .defaultClient))
        controller.add(WeakScriptMessageHandler(self), contentWorld: .defaultClient, name: WebMediaScript.messageName)
        configuration.userContentController = controller
        return configuration
    }

    /// Non-private tabs reopen after a relaunch.
    private func saveTabs() {
        let saved = tabs.filter { !$0.isPrivate }
        defaults.set(saved.map { WebSite.isWeb($0.url) ? $0.url?.absoluteString ?? "" : "" }, forKey: Keys.tabs)
        if let index = saved.firstIndex(where: { $0.id == selectedTabID }) {
            defaults.set(index, forKey: Keys.selectedTab)
        }
    }

    // MARK: Hosting

    /// Shows the selected tab in `container` (the visible Web page).
    func attach(to container: NSView) {
        // The page may already be gone (attach is deferred a run-loop turn).
        guard container.window != nil else { return }
        host = container
        for tab in tabs where tab.id != selectedTabID && tab.webView.superview === container {
            if let window = parkingWindow { park(tab.webView, in: window) }
        }
        guard let webView = selectedTab?.webView, webView.superview !== container else { return }
        webView.removeFromSuperview()
        webView.frame = container.bounds
        webView.autoresizingMask = [.width, .height]
        container.addSubview(webView)
    }

    /// The visible page's container moved or resized.
    func hostLayoutChanged(_ container: NSView) {
        guard container === host, let window = container.window else { return }
        viewportFrame = window.convertToScreen(container.convert(container.bounds, to: nil))
    }

    /// Moves every tab into the hidden parking window so they keep running (and playing).
    func park() {
        host = nil
        let window = parkingWindow ?? makeParkingWindow()
        parkingWindow = window
        if let viewportFrame, window.frame != viewportFrame { window.setFrame(viewportFrame, display: false) }
        for tab in tabs { park(tab.webView, in: window) }
    }

    /// Parks only if `container` is still the host (another panel may have taken the view).
    func parkIfHosted(in container: NSView) {
        if host === container || host == nil { park() }
    }

    private func park(_ webView: WKWebView, in window: NSWindow) {
        guard webView.superview !== window.contentView else { return }
        webView.removeFromSuperview()
        webView.frame = window.contentView?.bounds ?? webView.frame
        webView.autoresizingMask = [.width, .height]
        window.contentView?.addSubview(webView)
    }

    private func makeParkingWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 800, height: 380),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.alphaValue = 0
        window.hasShadow = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.level = .normal - 1
        window.orderBack(nil) // "visible" to WebKit (keeps media and timers running), invisible to the user
        return window
    }

    // MARK: Navigation

    func go(_ input: String) {
        guard let url = WebAddress.resolve(input, engine: searchEngine) else { return }
        selectedTab?.load(url)
    }

    func open(_ bookmark: Bookmark) { go(bookmark.url) }

    func goBack() {
        selectedTab?.grantTrust()
        webView?.goBack()
    }

    func goForward() {
        selectedTab?.grantTrust()
        webView?.goForward()
    }

    func reload() {
        selectedTab?.grantTrust()
        webView?.reload()
    }

    func stopLoading() { webView?.stopLoading() }
    func exitPageFullscreen() { webView?.evaluateJavaScript("document.exitFullscreen()") }

    func addBookmarkForCurrentPage() {
        guard !urlString.isEmpty, !bookmarks.contains(where: { $0.url == urlString }) else { return }
        let label = title.isEmpty ? (URL(string: urlString)?.host() ?? urlString) : String(title.prefix(24))
        bookmarks.append(Bookmark(label: label, url: urlString))
    }

    func removeBookmark(_ bookmark: Bookmark) {
        bookmarks.removeAll { $0.url == bookmark.url }
    }

    // MARK: Site settings

    var currentSite: String? { selectedTab?.site }

    func settings(for site: String?) -> WebSiteSettings {
        site.flatMap { siteSettings[$0] } ?? WebSiteSettings()
    }

    func popupPolicy(for site: String?) -> PopupPolicy {
        settings(for: site).popups ?? protections.popups
    }

    /// Changes one site's settings. Content blocking, JavaScript and Lockdown take effect on a
    /// fresh load, so the site's tabs reload.
    func updateSettings(for site: String, _ change: (inout WebSiteSettings) -> Void) {
        let old = settings(for: site)
        var new = old
        change(&new)
        guard new != old else { return }
        siteSettings[site] = new.isDefault ? nil : new
        applyRulesToAllTabs()
        if new.zoom != old.zoom {
            for tab in tabs where tab.site == site { tab.webView.pageZoom = new.zoom }
        }
        if new.blocksContent != old.blocksContent || new.allowsJavaScript != old.allowsJavaScript || new.lockdown != old.lockdown
            || new.mobile != old.mobile {
            for tab in tabs where tab.site == site && tab.webView.url != nil {
                tab.grantTrust()
                tab.webView.reload()
            }
        }
    }

    func resetSettings(for site: String) {
        updateSettings(for: site) { $0 = WebSiteSettings() }
    }

    // MARK: Zoom, mobile site, find

    /// ⌘+ / ⌘− / ⌘0 for the current site (remembered per site).
    func zoom(by direction: Int) {
        guard let site = currentSite else { return }
        updateSettings(for: site) { $0.zoom = direction == 0 ? 1 : WebZoom.step($0.zoom, by: direction) }
    }

    var currentZoom: Double { settings(for: currentSite).zoom }

    /// Highlights the next (or previous) match on the page. False when there's none.
    func find(_ text: String, backwards: Bool = false) async -> Bool {
        guard let webView, !text.isEmpty else { return false }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.caseSensitive = false
        configuration.wraps = true
        return (try? await webView.find(text, configuration: configuration).matchFound) ?? false
    }

    func endFind() {
        webView?.evaluateJavaScript("window.getSelection().removeAllRanges()", in: nil, in: .defaultClient)
    }

    // MARK: Content blocking

    private func rules(for url: URL?) -> [FilterList] {
        guard protections.blocksContent, settings(for: WebSite.key(for: url)).blocksContent else { return [] }
        return FilterList.allCases.filter { protections.filterLists.contains($0) && contentBlocker.compiled[$0] != nil }
    }

    private func applyRules(to tab: WebTab, for url: URL?) {
        let lists = rules(for: url)
        let key = lists.map(\.storeID) + ["\(contentBlocker.generation)"]
        guard tab.appliedRules != key else { return }
        tab.contentController.removeAllContentRuleLists()
        for list in lists {
            if let compiled = contentBlocker.compiled[list] { tab.contentController.add(compiled) }
        }
        tab.appliedRules = key
    }

    private func applyRulesToAllTabs() {
        for tab in tabs { applyRules(to: tab, for: tab.url) }
    }

    // MARK: Notices

    private func post(_ kind: WebNotice.Kind, tab: WebTab, url: URL?, site: String) {
        if !tab.isPrivate {
            blockedLog.insert(WebNotice(kind: kind, tabID: tab.id, url: url, site: site), at: 0)
            blockedLog = Array(blockedLog.prefix(Self.blockedLogLimit))
        }
        if var current = notice, current.kind == kind, current.tabID == tab.id, current.site == site {
            current.count += 1
            current.url = url ?? current.url
            notice = current
        } else {
            notice = WebNotice(kind: kind, tabID: tab.id, url: url, site: site)
        }
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Theme.Motion.webNoticeDisplay))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    func dismissNotice() {
        noticeTask?.cancel()
        notice = nil
    }

    /// Goes where the blocked pop-up or redirect wanted to.
    func followNotice() {
        guard let notice, let tab = tabs.first(where: { $0.id == notice.tabID }) else { return }
        dismissNotice()
        guard let url = notice.url else { return }
        switch notice.kind {
        case .popup: newTab(url: url, isPrivate: tab.isPrivate)
        case .redirect: tab.load(url)
        }
    }

    /// Opens a logged pop-up or redirect in a new tab.
    func follow(_ entry: WebNotice) {
        guard let url = entry.url else { return }
        let isPrivate = tabs.first { $0.id == entry.tabID }?.isPrivate ?? false
        newTab(url: url, isPrivate: isPrivate)
    }

    func clearBlockedLog() { blockedLog = [] }

    /// "Always allow" for the notice's site, then follows it.
    func allowNoticeSite() {
        guard let notice, !notice.site.isEmpty else { return }
        updateSettings(for: notice.site) { settings in
            switch notice.kind {
            case .popup: settings.popups = .allow
            case .redirect: settings.allowsRedirects = true
            }
        }
        followNotice()
    }

    // MARK: Website data

    /// Clears the browser's saved data (private tabs keep theirs until they close).
    func clearData(_ kind: WebDataKind) async {
        let store = persistentStore ?? WKWebsiteDataStore(forIdentifier: Self.dataStoreID)
        await store.removeData(ofTypes: kind.types, modifiedSince: .distantPast)
        if kind == .everything { recentlyClosed = [] }
    }

    /// Clears everything one site stored (cookies, storage, cache), then reloads its tabs.
    func clearData(forSite site: String) async {
        let store = persistentStore ?? WKWebsiteDataStore(forIdentifier: Self.dataStoreID)
        let all = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: all)
        await store.removeData(ofTypes: all, for: records.filter { WebSite.key(forHost: $0.displayName) == site })
        for tab in tabs where tab.site == site && !tab.isPrivate { tab.webView.reload() }
    }

    func websiteData() async -> [WebDataRecord] {
        let store = persistentStore ?? WKWebsiteDataStore(forIdentifier: Self.dataStoreID)
        let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        return records.map { record in
            WebDataRecord(name: record.displayName, kinds: record.dataTypes.compactMap(Self.dataTypeLabel).sorted())
        }
        .sorted { $0.name < $1.name }
    }

    func removeData(for record: WebDataRecord) async {
        let store = persistentStore ?? WKWebsiteDataStore(forIdentifier: Self.dataStoreID)
        let all = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: all)
        await store.removeData(ofTypes: all, for: records.filter { $0.displayName == record.name })
    }

    private static func dataTypeLabel(_ type: String) -> String? {
        switch type {
        case WKWebsiteDataTypeCookies: "Cookies"
        case WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache,
             WKWebsiteDataTypeOfflineWebApplicationCache: "Cache"
        case WKWebsiteDataTypeLocalStorage, WKWebsiteDataTypeSessionStorage: "Storage"
        case WKWebsiteDataTypeIndexedDBDatabases, WKWebsiteDataTypeWebSQLDatabases: "Databases"
        case WKWebsiteDataTypeServiceWorkerRegistrations: "Service Workers"
        default: nil
        }
    }

    // MARK: WKNavigationDelegate

    nonisolated func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                             preferences: WKWebpagePreferences,
                             decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        MainActor.assumeIsolated {
            decisionHandler(decide(navigationAction, in: webView, preferences: preferences), preferences)
        }
    }

    private func decide(_ action: WKNavigationAction, in webView: WKWebView, preferences: WKWebpagePreferences) -> WKNavigationActionPolicy {
        // Downloads go to the Shelf, after a yes (WebDownloads).
        if action.shouldPerformDownload { return .download }
        guard let tab = tab(for: webView), action.targetFrame?.isMainFrame == true else { return .allow }
        let url = action.request.url
        // Web pages only: no app-launching schemes.
        if let scheme = url?.scheme?.lowercased(), !Self.allowedSchemes.contains(scheme) { return .cancel }
        // ⌘-click opens the link in a background tab.
        if action.navigationType == .linkActivated, action.modifierFlags.contains(.command), let url {
            newTab(url: url, isPrivate: tab.isPrivate, select: false)
            return .cancel
        }

        // `sourceFrame` is declared non-null but is nil for some navigations.
        let source = action.value(forKey: "sourceFrame") as? WKFrameInfo
        let fromSubframe = source.map { !$0.isMainFrame } ?? false
        let from = webView.url
        let fromSite = WebSite.key(for: from)
        let navigation = RedirectGuard.Navigation(from: from, to: url, type: action.navigationType,
                                                  fromSubframe: fromSubframe, isTrusted: tab.isTrusted)
        if protections.guardsRedirects, !settings(for: fromSite).allowsRedirects, RedirectGuard.blocks(navigation) {
            post(.redirect, tab: tab, url: url, site: fromSite ?? "")
            return .cancel
        }
        // A link click or form the page itself handled: its server redirects pass too.
        if !fromSubframe, [.linkActivated, .formSubmitted, .backForward, .reload].contains(action.navigationType) {
            tab.grantTrust()
        }

        let site = settings(for: WebSite.key(for: url))
        // "Mobile Site" needs its user agent on the request itself: swap it, then load again.
        let agent = site.mobile && WebSite.isWeb(url) ? WebUserAgent.mobile : nil
        // WebKit reports "no custom agent" as "".
        if (webView.customUserAgent.flatMap { $0.isEmpty ? nil : $0 }) != agent {
            webView.customUserAgent = agent
            if action.request.httpMethod == nil || action.request.httpMethod == "GET" {
                let request = action.request
                DispatchQueue.main.async { [weak tab] in
                    tab?.grantTrust()
                    tab?.webView.load(request)
                }
                return .cancel
            }
        }
        applyRules(to: tab, for: url)
        preferences.allowsContentJavaScript = site.allowsJavaScript
        if site.lockdown { preferences.isLockdownModeEnabled = true }
        if protections.upgradesToHTTPS, #available(macOS 15.2, *) {
            preferences.preferredHTTPSNavigationPolicy = .automaticFallbackToHTTP
        }
        return .allow
    }

    /// Pages WebKit can't display become downloads (asked about first); an embedded frame's
    /// never do — that's how ads push drive-by downloads.
    nonisolated func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                             decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void) {
        MainActor.assumeIsolated {
            if navigationResponse.canShowMIMEType { return decisionHandler(.allow) }
            decisionHandler(navigationResponse.isForMainFrame ? .download : .cancel)
        }
    }

    nonisolated func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        MainActor.assumeIsolated { downloads.track(download, page: webView.url) }
    }

    nonisolated func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        MainActor.assumeIsolated { downloads.track(download, page: webView.url) }
    }

    /// A new page starts out of fullscreen (the old page's script state is gone).
    nonisolated func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        MainActor.assumeIsolated {
            guard let tab = tab(for: webView) else { return }
            let hadMedia = tab.media != nil
            tab.didCommit()
            let zoom = settings(for: tab.site).zoom
            if webView.pageZoom != zoom { webView.pageZoom = zoom }
            if hadMedia { syncNowPlaying() }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated { tab(for: webView)?.endTrust() }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { navigationFailed(webView, error) }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { navigationFailed(webView, error) }
    }

    /// A navigation replaced by a newer one fails as "cancelled"; that one keeps its trust.
    private func navigationFailed(_ webView: WKWebView, _ error: Error) {
        let error = error as NSError
        let replaced = (error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled)
            || (error.domain == "WebKitErrorDomain" && error.code == 102) // interrupted by a policy change
        if !replaced { tab(for: webView)?.endTrust() }
    }

    // MARK: WKScriptMessageHandler

    /// WebFullscreen's script in a tab's top frame, or WebMediaScript in any frame.
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let webView = message.webView, let tab = tab(for: webView) else { return }
        if message.name == WebMediaScript.messageName {
            mediaChanged(in: tab, message: message)
        } else if message.frameInfo.isMainFrame, let on = message.body as? Bool {
            tab.isPageFullscreen = on
        }
    }

    // MARK: WKUIDelegate

    /// Pages never get the camera or microphone: a parked page must not keep them running
    /// (CLAUDE.md: camera only while the Mirror page is visible).
    nonisolated func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                             initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                             decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void) {
        MainActor.assumeIsolated { decisionHandler(.deny) }
    }

    /// New windows go through the pop-up policy; allowed ones open as a tab.
    nonisolated func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                             for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        MainActor.assumeIsolated {
            guard let opener = tab(for: webView) else { return nil }
            let source = navigationAction.value(forKey: "sourceFrame") as? WKFrameInfo
            let isLink = navigationAction.navigationType == .linkActivated && source?.isMainFrame != false
            let site = WebSite.key(for: webView.url)
            let url = navigationAction.request.url.flatMap { $0.absoluteString.isEmpty ? nil : $0 }
            guard popupPolicy(for: site).allows(isLink: isLink) else {
                post(.popup, tab: opener, url: url, site: site ?? "")
                return nil
            }
            // WebKit's configuration keeps `window.opener` (sign-in pop-ups need it).
            let popup = makeTab(isPrivate: opener.isPrivate, configuration: configuration)
            popup.grantTrust()
            insert(popup)
            select(popup.id)
            return popup.webView
        }
    }

    /// `window.close()` from a page.
    nonisolated func webViewDidClose(_ webView: WKWebView) {
        MainActor.assumeIsolated {
            if let tab = tab(for: webView) { closeTab(tab.id) }
        }
    }
}

/// Shows the browser's web view while on screen; parks it again when removed.
struct WebViewHost: NSViewRepresentable {
    let browser: WebBrowser

    /// Attaches the web view the moment SwiftUI puts this container in a window (that can be a
    /// few run-loop turns after creation, e.g. when switching back to the Web tab).
    final class HostView: NSView {
        var onWindow: (() -> Void)?
        var onLayout: (() -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { onWindow?() }
        }
        override func layout() {
            super.layout()
            onLayout?()
        }
    }

    func makeNSView(context: Context) -> HostView {
        let container = HostView()
        // SwiftUI's clipShape doesn't clip AppKit content; round the layer itself.
        container.wantsLayer = true
        container.layer?.cornerRadius = Theme.Radius.webView
        container.layer?.masksToBounds = true
        container.onWindow = { [weak container, browser] in
            if let container { browser.attach(to: container) }
        }
        container.onLayout = { [weak container, browser] in
            if let container { browser.hostLayoutChanged(container) }
        }
        return container
    }

    func updateNSView(_ container: HostView, context: Context) {}

    static func dismantleNSView(_ container: HostView, coordinator: ()) {
        // The page went away (tab switch or panel closed): keep the page alive off-screen.
        if let webView = container.subviews.first as? WKWebView, let browser = webView.navigationDelegate as? WebBrowser {
            browser.parkIfHosted(in: container)
        }
    }
}
