import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 "Web" — address field (plain words → search engine from Settings), bookmarks.
/// Covers the pure `WebAddress.resolve(_:engine:)`, `SearchEngine`, and `WebBrowser`'s persistence of the
/// search engine and bookmarks in an injected `UserDefaults`. `start()` is never called (no WKWebView).

// MARK: - Helpers

/// The `q` value as a search engine's server sees it: `application/x-www-form-urlencoded` decoding,
/// where a literal `+` means a space.
private func serverQuery(_ url: URL?) -> String? {
    guard let url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
          let raw = components.percentEncodedQueryItems?.first(where: { $0.name == "q" })?.value else { return nil }
    return raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
}

/// The `q` value as Foundation decodes it (RFC 3986: `+` stays `+`).
private func componentsQuery(_ url: URL?) -> String? {
    guard let url else { return nil }
    return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value
}

private func expectedHost(_ engine: SearchEngine) -> String {
    switch engine {
    case .duckDuckGo: "duckduckgo.com"
    case .google: "www.google.com"
    case .bing: "www.bing.com"
    case .kagi: "kagi.com"
    }
}

private func expectedPath(_ engine: SearchEngine) -> String {
    engine == .duckDuckGo ? "/" : "/search"
}

/// True when `url` is a search on `engine`'s results page for exactly `query` (decoded both ways that matter).
private func isSearch(_ url: URL?, engine: SearchEngine, query: String) -> Bool {
    guard let url else { return false }
    return url.scheme == "https" && url.host() == expectedHost(engine) && url.path() == expectedPath(engine)
        && componentsQuery(url) == query && serverQuery(url) == query
}

/// A fresh, isolated defaults suite; removed when the instance goes away.
private final class DefaultsSuite: @unchecked Sendable {
    let name = "WebAddressTests-\(UUID().uuidString)"
    let defaults: UserDefaults

    init() { defaults = UserDefaults(suiteName: name)! }

    deinit { defaults.removePersistentDomain(forName: name) }
}

// MARK: - WebAddress.resolve

struct WebAddressResolveTests {
    @Test("Empty or whitespace-only input resolves to nil", arguments: ["", " ", "   ", "\n", "\t", " \n\t "])
    func emptyIsNil(_ input: String) {
        for engine in SearchEngine.allCases {
            #expect(WebAddress.resolve(input, engine: engine) == nil)
        }
    }

    @Test func bareDomainGetsHTTPS() {
        let url = WebAddress.resolve("apple.com", engine: .google)
        #expect(url?.absoluteString == "https://apple.com")
        #expect(url?.host() == "apple.com")
    }

    @Test func surroundingWhitespaceIsTrimmed() {
        #expect(WebAddress.resolve("  apple.com \n", engine: .google)?.absoluteString == "https://apple.com")
    }

    @Test func bareDomainKeepsPathAndQuery() throws {
        let url = try #require(WebAddress.resolve("apple.com/path?q=1", engine: .duckDuckGo))
        #expect(url.absoluteString == "https://apple.com/path?q=1")
        #expect(url.host() == "apple.com")
        #expect(url.path() == "/path")
        #expect(url.query() == "q=1")
    }

    @Test func bareDomainWithPortGetsHTTPS() {
        let url = WebAddress.resolve("example.com:8080", engine: .duckDuckGo)
        #expect(url?.absoluteString == "https://example.com:8080")
        #expect(url?.port == 8080)
    }

    @Test("Explicit http(s) URLs are kept as typed", arguments: ["https://x.y", "http://x.y", "https://x.y/a/b?c=d#e"])
    func explicitSchemeKept(_ input: String) {
        for engine in SearchEngine.allCases {
            #expect(WebAddress.resolve(input, engine: engine)?.absoluteString == input)
        }
    }

    @Test func uppercaseSchemeIsAccepted() throws {
        let url = try #require(WebAddress.resolve("HTTPS://X.Y", engine: .google))
        #expect(url.scheme?.lowercased() == "https")
        #expect(url.host()?.lowercased() == "x.y")
        #expect(url.absoluteString == "HTTPS://X.Y") // kept verbatim; WebKit normalizes case itself
    }

    @Test func localhostWithPortGetsHTTP() {
        let url = WebAddress.resolve("localhost:3000", engine: .google)
        #expect(url?.absoluteString == "http://localhost:3000")
        #expect(url?.host() == "localhost")
        #expect(url?.port == 3000)
    }

    @Test func bareLocalhostGetsHTTP() {
        #expect(WebAddress.resolve("localhost", engine: .google)?.absoluteString == "http://localhost")
        #expect(WebAddress.resolve("localhost/admin", engine: .google)?.absoluteString == "http://localhost/admin")
    }

    @Test func ipv4WithPortAndPathGetsHTTP() {
        let url = WebAddress.resolve("192.168.1.10:8080/x", engine: .bing)
        #expect(url?.absoluteString == "http://192.168.1.10:8080/x")
        #expect(url?.host() == "192.168.1.10")
        #expect(url?.port == 8080)
        #expect(url?.path() == "/x")
        #expect(WebAddress.resolve("127.0.0.1", engine: .bing)?.absoluteString == "http://127.0.0.1")
    }

    @Test func notQuiteAnIPv4GetsHTTPS() {
        // 256 is not a valid octet, so it is treated like any dotted host.
        #expect(WebAddress.resolve("10.0.0.256", engine: .bing)?.scheme == "https")
    }

    @Test func fileURLIsKept() {
        let url = WebAddress.resolve("file:///tmp/a.html", engine: .duckDuckGo)
        #expect(url?.absoluteString == "file:///tmp/a.html")
        #expect(url?.isFileURL == true)
        #expect(url?.path() == "/tmp/a.html")
    }

    @Test func aboutBlankIsKept() {
        let url = WebAddress.resolve("about:blank", engine: .duckDuckGo)
        #expect(url?.absoluteString == "about:blank")
        #expect(url?.scheme == "about")
    }

    @Test("Plain words search with the chosen engine",
          arguments: SearchEngine.allCases, ["swift concurrency", "swiftui", "what is 3.5", "x.y z"])
    func plainWordsSearch(_ engine: SearchEngine, _ query: String) {
        #expect(isSearch(WebAddress.resolve(query, engine: engine), engine: engine, query: query))
    }

    @Test("Characters that need encoding survive the round trip",
          arguments: SearchEngine.allCases, ["a/b", "日本語", "50% off", "a=b&c=d", "what? #1", "\"quoted\""])
    func encodedQueries(_ engine: SearchEngine, _ query: String) throws {
        let url = try #require(WebAddress.resolve(query, engine: engine))
        #expect(isSearch(url, engine: engine, query: query))
        // `&`, `=`, `#` and `%` must not leak into the query structure.
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.count == 1)
        #expect(url.fragment == nil)
    }

    @Test(arguments: SearchEngine.allCases)
    func ampersandIsEncoded(_ engine: SearchEngine) throws {
        let url = try #require(WebAddress.resolve("c++ & rust", engine: engine))
        #expect(url.host() == expectedHost(engine))
        #expect(componentsQuery(url) == "c++ & rust")
        #expect(url.absoluteString.contains("%26"))
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.count == 1)
    }

    /// `URLComponents.queryItems` leaves `+` unescaped and search engines decode it as a space,
    /// so the resolver encodes it ("c++ & rust" must be searched as typed).
    @Test(arguments: SearchEngine.allCases)
    func plusIsEncodedForSearchEngines(_ engine: SearchEngine) {
        let url = WebAddress.resolve("c++ & rust", engine: engine)
        #expect(serverQuery(url) == "c++ & rust")
        #expect(url?.absoluteString.contains("%2B") == true)
    }

    @Test("Malformed hosts search instead", arguments: [".com", "a.", "."])
    func malformedHostsSearch(_ input: String) {
        #expect(isSearch(WebAddress.resolve(input, engine: .kagi), engine: .kagi, query: input))
    }

    @Test("Dotted text that isn't a domain searches", arguments: ["a..b", "3.14", "user@example.com", "1.5x"])
    func notDomainsSearch(_ input: String) {
        #expect(isSearch(WebAddress.resolve(input, engine: .google), engine: .google, query: input))
    }

    @Test("Real domains still navigate", arguments: ["node.js", "sub.example.co.uk", "my-site.dev/path"])
    func domainsNavigate(_ input: String) {
        #expect(WebAddress.resolve(input, engine: .google)?.absoluteString == "https://" + input)
    }

    @Test func ipv6LiteralOpensOverHTTP() {
        #expect(WebAddress.resolve("[::1]:8080", engine: .google)?.absoluteString == "http://[::1]:8080")
    }

    @Test("Disallowed schemes become searches, never navigations",
          arguments: ["javascript:alert(1)", "JavaScript:alert(document.cookie)", "javascript:alert(1)//x.y",
                      "ftp://x", "ftp://x.y", "data:text/html,hi", "mailto:a@b.co", "https://", "http:x.y"])
    func disallowedSchemesSearch(_ input: String) throws {
        for engine in SearchEngine.allCases {
            let url = try #require(WebAddress.resolve(input, engine: engine))
            #expect(url.scheme == "https")
            #expect(url.host() == expectedHost(engine))
            #expect(componentsQuery(url) == input)
        }
    }

    @Test("No input ever resolves to a javascript: URL",
          arguments: ["javascript:alert(1)", " javascript:alert(1) ", "JAVASCRIPT:void(0)", "javascript:x.y",
                      "javascript://x.y/%0Aalert(1)", "javascript:alert(1) foo"])
    func neverJavaScript(_ input: String) {
        for engine in SearchEngine.allCases {
            let scheme = WebAddress.resolve(input, engine: engine)?.scheme?.lowercased()
            #expect(scheme != "javascript")
        }
    }
}

// MARK: - SearchEngine

struct SearchEngineTests {
    @Test func labels() {
        #expect(SearchEngine.duckDuckGo.label == "DuckDuckGo")
        #expect(SearchEngine.google.label == "Google")
        #expect(SearchEngine.bing.label == "Bing")
        #expect(SearchEngine.kagi.label == "Kagi")
        #expect(SearchEngine.allCases == [.duckDuckGo, .google, .bing, .kagi])
    }

    @Test(arguments: SearchEngine.allCases)
    func searchURLShape(_ engine: SearchEngine) throws {
        let url = try #require(engine.url(for: "swift testing"))
        #expect(isSearch(url, engine: engine, query: "swift testing"))
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) == ["q"])
    }

    @Test func rawValuesAreStable() {
        // Persisted in defaults; renaming a case would silently reset the user's choice.
        #expect(SearchEngine.allCases.map(\.rawValue) == ["duckDuckGo", "google", "bing", "kagi"])
    }
}

// MARK: - Bookmarks and persistence

@MainActor
struct WebBrowserPersistenceTests {
    private let suite = DefaultsSuite()

    @Test func bookmarkIdentityIsItsURL() {
        let a = Bookmark(label: "A", url: "https://a.example")
        #expect(a.id == "https://a.example")
        #expect(Bookmark(label: "B", url: "https://a.example").id == a.id)
    }

    @Test func defaultBookmarksAreValidHTTPSURLs() {
        #expect(WebBrowser.defaultBookmarks.map(\.label) == ["Apple Docs", "GitHub", "Hacker News", "Weather"])
        // The forecast site's front page: no place is built in.
        #expect(WebBrowser.defaultBookmarks.last?.url == "https://www.weather.gov")
        for bookmark in WebBrowser.defaultBookmarks {
            let url = URL(string: bookmark.url)
            #expect(url?.scheme == "https", "\(bookmark.label)")
            #expect(url?.host() != nil, "\(bookmark.label)")
        }
        #expect(Set(WebBrowser.defaultBookmarks.map(\.id)).count == WebBrowser.defaultBookmarks.count)
    }

    @Test func freshDefaultsUseDuckDuckGoAndDefaultBookmarks() {
        let browser = WebBrowser(defaults: suite.defaults)
        #expect(browser.searchEngine == .duckDuckGo)
        #expect(browser.bookmarks == WebBrowser.defaultBookmarks)
        #expect(browser.webView == nil)
        #expect(browser.urlString.isEmpty)
    }

    @Test func searchEnginePersists() {
        let browser = WebBrowser(defaults: suite.defaults)
        browser.searchEngine = .kagi
        #expect(WebBrowser(defaults: suite.defaults).searchEngine == .kagi)
        browser.searchEngine = .bing
        #expect(WebBrowser(defaults: suite.defaults).searchEngine == .bing)
    }

    @Test func searchEngineIsolatedPerSuite() {
        WebBrowser(defaults: suite.defaults).searchEngine = .google
        let other = DefaultsSuite()
        #expect(WebBrowser(defaults: other.defaults).searchEngine == .duckDuckGo)
    }

    @Test func unknownSavedEngineFallsBackToDuckDuckGo() {
        suite.defaults.set("altavista", forKey: "webSearchEngine")
        #expect(WebBrowser(defaults: suite.defaults).searchEngine == .duckDuckGo)
    }

    @Test func bookmarksPersist() {
        let browser = WebBrowser(defaults: suite.defaults)
        let custom = [Bookmark(label: "Swift", url: "https://swift.org"), Bookmark(label: "日本", url: "https://example.jp/日本")]
        browser.bookmarks = custom
        #expect(WebBrowser(defaults: suite.defaults).bookmarks == custom)
    }

    @Test func corruptSavedBookmarksFallBackToDefaults() {
        suite.defaults.set(Data("not json".utf8), forKey: "webBookmarks")
        #expect(WebBrowser(defaults: suite.defaults).bookmarks == WebBrowser.defaultBookmarks)
    }

    @Test func removeBookmark() {
        let browser = WebBrowser(defaults: suite.defaults)
        let hackerNews = WebBrowser.defaultBookmarks[2]
        browser.removeBookmark(hackerNews)
        #expect(browser.bookmarks == WebBrowser.defaultBookmarks.filter { $0 != hackerNews })
        #expect(WebBrowser(defaults: suite.defaults).bookmarks == browser.bookmarks)
    }

    @Test func removeBookmarkMatchesByURL() {
        let browser = WebBrowser(defaults: suite.defaults)
        let target = WebBrowser.defaultBookmarks[1]
        browser.removeBookmark(Bookmark(label: "renamed", url: target.url))
        #expect(!browser.bookmarks.contains { $0.url == target.url })
        #expect(browser.bookmarks.count == WebBrowser.defaultBookmarks.count - 1)
    }

    @Test func removeUnknownBookmarkChangesNothing() {
        let browser = WebBrowser(defaults: suite.defaults)
        browser.removeBookmark(Bookmark(label: "x", url: "https://nowhere.example"))
        #expect(browser.bookmarks == WebBrowser.defaultBookmarks)
    }

    @Test func removingEveryBookmarkPersistsEmptyNotDefaults() {
        let browser = WebBrowser(defaults: suite.defaults)
        for bookmark in WebBrowser.defaultBookmarks { browser.removeBookmark(bookmark) }
        #expect(browser.bookmarks.isEmpty)
        #expect(WebBrowser(defaults: suite.defaults).bookmarks.isEmpty)
    }

    @Test func addBookmarkWithoutCurrentPageIsNoOp() {
        let browser = WebBrowser(defaults: suite.defaults)
        browser.addBookmarkForCurrentPage()
        #expect(browser.bookmarks == WebBrowser.defaultBookmarks)
        #expect(suite.defaults.data(forKey: "webBookmarks") == nil) // nothing was written
    }

    @Test func goWithoutWebViewDoesNothing() {
        let browser = WebBrowser(defaults: suite.defaults)
        browser.go("apple.com")
        browser.go("   ")
        #expect(browser.webView == nil)
        #expect(browser.urlString.isEmpty)
    }
}
