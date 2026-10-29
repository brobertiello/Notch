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

/// The Web tab's single, long-lived browser (SPEC §2.2 Web). Logins persist in a named website
/// data store. When the panel closes (or another tab shows), the web view is parked in a hidden
/// off-screen window instead of being destroyed, so pages — and their audio — keep running.
/// Disabling the module tears it down completely.
@MainActor
@Observable
final class WebBrowser: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private(set) var urlString = ""
    private(set) var title = ""
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isLoading = false
    /// The page asked for fullscreen; the Web page hides its toolbar so the page fills the notch.
    private(set) var isPageFullscreen = false

    var searchEngine: SearchEngine {
        didSet { defaults.set(searchEngine.rawValue, forKey: Keys.engine) }
    }
    var bookmarks: [Bookmark] {
        didSet { if let data = try? JSONEncoder().encode(bookmarks) { defaults.set(data, forKey: Keys.bookmarks) } }
    }

    static let defaultBookmarks = [
        Bookmark(label: "Apple Docs", url: "https://developer.apple.com/documentation/appkit/nspanel"),
        Bookmark(label: "GitHub", url: "https://github.com/notifications"),
        Bookmark(label: "Hacker News", url: "https://news.ycombinator.com"),
        Bookmark(label: "Weather", url: "https://forecast.weather.gov/MapClick.php?lat=37.3230&lon=-122.0322"),
    ]

    /// Created on `start()`, released on `stop()`.
    @ObservationIgnored private(set) var webView: WKWebView?
    @ObservationIgnored private var parkingWindow: NSWindow?
    /// The page's container currently showing the web view (nil = parked).
    @ObservationIgnored private weak var host: NSView?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private let defaults: UserDefaults

    private enum Keys {
        static let engine = "webSearchEngine"
        static let bookmarks = "webBookmarks"
        static let lastURL = "webLastURL"
    }

    /// Fixed so cookies and logins survive relaunches.
    private static let dataStoreID = UUID(uuidString: "6E6F7463-6857-6562-0000-000000000001")!

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        searchEngine = defaults.string(forKey: Keys.engine).flatMap(SearchEngine.init(rawValue:)) ?? .duckDuckGo
        bookmarks = defaults.data(forKey: Keys.bookmarks).flatMap { try? JSONDecoder().decode([Bookmark].self, from: $0) }
            ?? Self.defaultBookmarks
        super.init()
    }

    // MARK: Lifecycle

    func start() {
        guard webView == nil else { return }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: Self.dataStoreID)
        configuration.mediaTypesRequiringUserActionForPlayback = []
        // Element full screen would move the web view into WebKit's own window, out of the
        // panel and out of reach of parking. WebFullscreen fills the notch instead.
        configuration.preferences.isElementFullscreenEnabled = false
        configuration.userContentController.addUserScript(
            WKUserScript(source: WebFullscreen.script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        configuration.userContentController.add(self, name: WebFullscreen.messageName)
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 380), configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.setValue(false, forKey: "drawsBackground") // no white flash behind the dark panel
        self.webView = webView
        observe(webView)
        park()
        let start = defaults.string(forKey: Keys.lastURL).flatMap(URL.init(string:))
            ?? bookmarks.first.flatMap { URL(string: $0.url) }
        if let start { webView.load(URLRequest(url: start)) }
    }

    func stop() {
        observations = []
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: WebFullscreen.messageName)
        isPageFullscreen = false
        webView?.stopLoading()
        webView?.removeFromSuperview()
        webView?.navigationDelegate = nil
        webView?.uiDelegate = nil
        webView = nil
        parkingWindow?.orderOut(nil)
        parkingWindow = nil
        isLoading = false
    }

    // MARK: Hosting

    /// Moves the web view into `container` (the visible Web page).
    func attach(to container: NSView) {
        // The page may already be gone (attach is deferred a run-loop turn).
        guard let webView, container.window != nil else { return }
        host = container
        webView.removeFromSuperview()
        webView.frame = container.bounds
        webView.autoresizingMask = [.width, .height]
        container.addSubview(webView)
    }

    /// Moves the web view into the hidden off-screen window so it keeps running (and playing).
    func park() {
        guard let webView else { return }
        host = nil
        let window = parkingWindow ?? makeParkingWindow()
        parkingWindow = window
        webView.removeFromSuperview()
        webView.frame = window.contentView?.bounds ?? webView.frame
        window.contentView?.addSubview(webView)
    }

    /// Parks only if `container` is still the host (another panel may have taken the view).
    func parkIfHosted(in container: NSView) {
        if host === container || host == nil { park() }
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
        webView?.load(URLRequest(url: url))
    }

    func open(_ bookmark: Bookmark) { go(bookmark.url) }
    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }
    func reload() { webView?.reload() }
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

    // MARK: State

    private func observe(_ webView: WKWebView) {
        func watch<Value>(_ keyPath: KeyPath<WKWebView, Value>) -> NSKeyValueObservation {
            webView.observe(keyPath, options: [.initial, .new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.syncState() }
            }
        }
        observations = [watch(\.url), watch(\.title), watch(\.canGoBack), watch(\.canGoForward), watch(\.isLoading)]
    }

    private func syncState() {
        guard let webView else { return }
        urlString = webView.url?.absoluteString ?? ""
        title = webView.title ?? ""
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        isLoading = webView.isLoading
        if let url = webView.url, url.scheme?.hasPrefix("http") == true { defaults.set(url.absoluteString, forKey: Keys.lastURL) }
    }

    /// A new page starts out of fullscreen (the old page's script state is gone).
    nonisolated func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        MainActor.assumeIsolated { isPageFullscreen = false }
    }

    /// From WebFullscreen's script in the top frame.
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let on = message.body as? Bool else { return }
        isPageFullscreen = on
    }

    /// Pages never get the camera or microphone: a parked page must not keep them running
    /// (CLAUDE.md: camera only while the Mirror page is visible).
    nonisolated func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                             initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                             decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void) {
        MainActor.assumeIsolated { decisionHandler(.deny) }
    }

    /// Links that open new windows load in place (there's only one tab).
    nonisolated func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                             for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        MainActor.assumeIsolated {
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url { webView.load(URLRequest(url: url)) }
        }
        return nil
    }
}

/// Shows the browser's web view while on screen; parks it again when removed.
struct WebViewHost: NSViewRepresentable {
    let browser: WebBrowser

    /// Attaches the web view the moment SwiftUI puts this container in a window (that can be a
    /// few run-loop turns after creation, e.g. when switching back to the Web tab).
    final class HostView: NSView {
        var onWindow: (() -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { onWindow?() }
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
