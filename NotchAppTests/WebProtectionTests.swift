import Foundation
import Testing
import WebKit
@testable import Notch

/// Spec: SPEC §2.2 "Web" — protections. Covers the pure filter-list conversion, site keys, the
/// redirect guard and pop-up policy, the saved settings' decoding, and `WebBrowser`'s
/// persistence of protections and site exceptions. `start()` is never called (no WKWebView).

/// WebKit matches `url-filter` case-insensitively; NSRegularExpression accepts the same subset.
private func matches(_ filter: String, _ url: String) -> Bool {
    let regex = try! NSRegularExpression(pattern: filter, options: [.caseInsensitive])
    return regex.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil
}

private func rule(_ line: String) throws -> ContentRule {
    try #require(FilterListConverter.networkRule(line), "no rule for \(line)")
}

// MARK: - Network rules

struct FilterListNetworkTests {
    @Test func domainAnchorMatchesTheDomainAndSubdomainsOnly() throws {
        let filter = try rule("||ads.example.com^").trigger.urlFilter
        #expect(matches(filter, "https://ads.example.com/banner.js"))
        #expect(matches(filter, "http://cdn.ads.example.com/x"))
        #expect(matches(filter, "https://ads.example.com:8443/x"))
        #expect(!matches(filter, "https://notads.example.com/x"))
        #expect(!matches(filter, "https://ads.example.com.evil.net/x"))
        #expect(!matches(filter, "https://example.com/?u=ads.example.com"))
    }

    @Test func plainBlockRule() throws {
        let converted = try rule("||tracker.net^")
        #expect(converted.action == .init(type: ContentRule.block))
        #expect(converted.trigger.resourceType == nil)
        #expect(converted.trigger.loadType == nil)
    }

    @Test func wildcardsAnchorsAndSeparators() throws {
        let filter = try rule("/banner/*/ad_^").trigger.urlFilter
        #expect(matches(filter, "https://site.com/banner/123/ad_/x"))
        #expect(matches(filter, "https://site.com/banner/a/b/ad_?q"))
        #expect(!matches(filter, "https://site.com/banner/123/ad_x"))

        let start = try rule("|https://bad.").trigger.urlFilter
        #expect(start.hasPrefix("^"))
        #expect(matches(start, "https://bad.example/"))
        #expect(!matches(start, "http://x.com/?https://bad."))

        let end = try rule("swf|").trigger.urlFilter
        #expect(matches(end, "https://x.com/movie.swf"))
        #expect(!matches(end, "https://x.com/movie.swf?x"))
    }

    @Test func regexSpecialsAreEscaped() throws {
        let filter = try rule("/ads.php?id=").trigger.urlFilter
        #expect(matches(filter, "https://x.com/ads.php?id=3"))
        #expect(!matches(filter, "https://x.com/adsXphpid="))
    }

    @Test func leadingAndTrailingWildcardsAreTrimmed() throws {
        #expect(try rule("*/adframe/*").trigger.urlFilter == "/adframe/")
    }

    @Test func partyOptions() throws {
        #expect(try rule("||cdn.com^$third-party").trigger.loadType == ["third-party"])
        #expect(try rule("||cdn.com^$3p").trigger.loadType == ["third-party"])
        #expect(try rule("||cdn.com^$~third-party").trigger.loadType == ["first-party"])
        #expect(try rule("||cdn.com^$1p").trigger.loadType == ["first-party"])
    }

    @Test func resourceTypes() throws {
        #expect(try rule("||x.com^$script,image").trigger.resourceType == ["image", "script"])
        #expect(try rule("||x.com^$stylesheet").trigger.resourceType == ["style-sheet"])
        #expect(try rule("||x.com^$xmlhttprequest").trigger.resourceType == ["raw"])
        #expect(try rule("||x.com^$subdocument").trigger.resourceType == ["document"])
        #expect(try rule("||x.com^$popup").trigger.resourceType == ["popup"])
        let negated = try rule("||x.com^$~script").trigger.resourceType
        #expect(negated == FilterListConverter.allResourceTypes.filter { $0 != "script" })
    }

    @Test func domainOption() throws {
        let included = try rule("/ad.js$domain=a.com|b.org").trigger
        #expect(included.ifDomain == ["*a.com", "*b.org"])
        #expect(included.unlessDomain == nil)

        let excluded = try rule("/ad.js$domain=~a.com").trigger
        #expect(excluded.unlessDomain == ["*a.com"])
        #expect(excluded.ifDomain == nil)

        // WebKit can't mix the two; the positive list wins.
        let mixed = try rule("/ad.js$domain=a.com|~sub.a.com").trigger
        #expect(mixed.ifDomain == ["*a.com"])
        #expect(mixed.unlessDomain == nil)
    }

    @Test("Entity-only domains would widen the rule to every site, so it's dropped")
    func entityDomainsDropTheRule() {
        #expect(FilterListConverter.networkRule("/ad.js$domain=example.*") == nil)
    }

    @Test func matchCase() throws {
        let converted = try rule("/BannerAd.$match-case")
        #expect(converted.trigger.isCaseSensitive == true)
    }

    @Test func importantIsIgnored() throws {
        #expect(try rule("||x.com^$important").trigger.urlFilter == (try rule("||x.com^").trigger.urlFilter))
    }

    @Test func exceptions() throws {
        let exception = try rule("@@||cdn.com/player.js$script")
        #expect(exception.action.type == ContentRule.ignorePrevious)
        #expect(exception.trigger.resourceType == ["script"])
    }

    @Test func documentExceptionAllowlistsTheSite() throws {
        let exception = try rule("@@||trusted.com^$document")
        #expect(exception.action.type == ContentRule.ignorePrevious)
        #expect(exception.trigger.urlFilter == ".*")
        #expect(exception.trigger.ifDomain == ["*trusted.com"])
    }

    @Test("Unsupported rules are skipped, not approximated",
          arguments: ["/^https?:\\/\\/ads/", "||x.com^$redirect=noop.js", "||x.com^$csp=script-src 'none'",
                      "||x.com^$removeparam=utm", "||x.com^$badfilter", "||x.com^$rewrite=abp-resource:blank-js",
                      "||x.com^$elemhide", "||日本.jp^", "*", "$script", "||x.com^$~domain=a.com"])
    func unsupportedRules(_ line: String) {
        #expect(FilterListConverter.networkRule(line) == nil)
    }

    @Test("A $ inside the pattern isn't an option separator")
    func dollarInPattern() throws {
        let converted = try rule("/price$x.js")
        #expect(converted.trigger.resourceType == nil)
        #expect(matches(converted.trigger.urlFilter, "https://x.com/price$x.js"))
    }
}

// MARK: - Element hiding and whole lists

struct FilterListCosmeticTests {
    @Test func genericSelectorsAreGrouped() throws {
        let lines = (0..<(FilterListConverter.selectorsPerRule + 5)).map { "##.ad-\($0)" }
        let result = FilterListConverter.convert(lines.joined(separator: "\n"))
        #expect(result.hides.count == 2)
        let first = try #require(result.hides.first)
        #expect(first.action.type == ContentRule.hide)
        #expect(first.trigger.urlFilter == ".*")
        #expect(first.trigger.ifDomain == nil)
        #expect(first.action.selector?.hasPrefix(".ad-0, .ad-1, ") == true)
    }

    @Test func domainScopedSelectors() throws {
        let result = FilterListConverter.convert("""
        example.com,news.example.org##.sponsor
        example.com,news.example.org##div[id^="ad-"]
        ~safe.com##.promo
        """)
        #expect(result.hides.count == 2)
        let scoped = try #require(result.hides.first { $0.trigger.ifDomain != nil })
        #expect(scoped.trigger.ifDomain == ["*example.com", "*news.example.org"])
        #expect(scoped.action.selector == ".sponsor, div[id^=\"ad-\"]")
        let unless = try #require(result.hides.first { $0.trigger.unlessDomain != nil })
        #expect(unless.trigger.unlessDomain == ["*safe.com"])
        #expect(unless.action.selector == ".promo")
    }

    @Test("Procedural, scriptlet and exception cosmetics are skipped",
          arguments: ["example.com##.x:has-text(Sponsored)", "example.com##+js(abort-on-property-read, x)",
                      "##.ad:-abp-contains(x)", "example.com#@#.ad", "example.com#?#.ad:has(> .x)",
                      "example.com#$#body { overflow: auto }", "example.com##div:style(display: none)",
                      "example.com$$script[data-ad]", "example.*##.ad", "##.x:upward(2)"])
    func unsupportedCosmetics(_ line: String) {
        let result = FilterListConverter.convert(line)
        #expect(result.hides.isEmpty)
        #expect(result.blocks.isEmpty)
        #expect(result.skipped == 1)
    }

    @Test func commentsAndHeadersAreIgnored() {
        let result = FilterListConverter.convert("""
        [Adblock Plus 2.0]
        ! Title: Test
        # hosts-style comment

        ||ads.com^
        """)
        #expect(result.blocks.count == 1)
        #expect(result.skipped == 0)
    }

    @Test("Exceptions come after blocks and hiding, so ignore-previous-rules reaches them")
    func ruleOrder() {
        let result = FilterListConverter.convert("""
        @@||ads.com/ok.js
        ##.banner
        ||ads.com^
        """)
        #expect(result.rules.map(\.action.type) == [ContentRule.block, ContentRule.hide, ContentRule.ignorePrevious])
    }

    @Test func jsonUsesWebKitKeys() throws {
        let json = try FilterListConverter.json(FilterListConverter.convert("||ads.com^$third-party,script,domain=a.com").rules)
        #expect(json.contains("\"url-filter\""))
        #expect(json.contains("\"load-type\":[\"third-party\"]"))
        #expect(json.contains("\"resource-type\":[\"script\"]"))
        #expect(json.contains("\"if-domain\":[\"*a.com\"]"))
        #expect(json.contains("\"type\":\"block\""))
        // Unset options are left out, not written as null.
        #expect(!json.contains("null"))
    }
}

// MARK: - Sites, redirects, pop-ups

struct WebSiteTests {
    @Test(arguments: [
        ("www.example.com", "example.com"), ("a.b.example.com", "example.com"), ("example.com", "example.com"),
        ("news.bbc.co.uk", "bbc.co.uk"), ("shop.example.com.au", "example.com.au"), ("Example.COM.", "example.com"),
        ("localhost", "localhost"), ("127.0.0.1", "127.0.0.1"), ("::1", "::1"), ("sub.example.io", "example.io"),
    ])
    func siteKeys(_ host: String, _ site: String) {
        #expect(WebSite.key(forHost: host) == site)
    }

    @Test func urlsWithoutHostsHaveNoSite() {
        #expect(WebSite.key(for: URL(string: "about:blank")) == nil)
        #expect(WebSite.key(for: nil) == nil)
        #expect(WebSite.key(for: URL(string: "https://www.apple.com/mac")) == "apple.com")
    }
}

struct RedirectGuardTests {
    private func navigation(_ from: String?, _ to: String, type: WKNavigationType = .other,
                            fromSubframe: Bool = false, trusted: Bool = false) -> RedirectGuard.Navigation {
        .init(from: from.flatMap(URL.init(string:)), to: URL(string: to), type: type,
              fromSubframe: fromSubframe, isTrusted: trusted)
    }

    @Test func scriptRedirectToAnotherSiteIsBlocked() {
        #expect(RedirectGuard.blocks(navigation("https://stream.example/watch", "https://ads.evil/landing")))
    }

    @Test func sameSiteIsAllowed() {
        #expect(!RedirectGuard.blocks(navigation("https://www.example.com/a", "https://video.example.com/b")))
    }

    @Test func userStartedNavigationsAreAllowed() {
        let from = "https://stream.example/watch"
        for type in [WKNavigationType.linkActivated, .formSubmitted, .formResubmitted, .backForward, .reload] {
            #expect(!RedirectGuard.blocks(navigation(from, "https://other.site/", type: type)), "\(type.rawValue)")
        }
        #expect(!RedirectGuard.blocks(navigation(from, "https://other.site/", trusted: true)))
    }

    @Test("Frames can't send the page elsewhere, even with a link")
    func subframesAreBlocked() {
        #expect(RedirectGuard.blocks(navigation("https://stream.example/", "https://ads.evil/",
                                                type: .linkActivated, fromSubframe: true)))
    }

    @Test func blankOrNonWebPagesAreLeftAlone() {
        #expect(!RedirectGuard.blocks(navigation(nil, "https://ads.evil/")))
        #expect(!RedirectGuard.blocks(navigation("about:blank", "https://ads.evil/")))
        #expect(!RedirectGuard.blocks(navigation("https://stream.example/", "about:blank")))
    }

    @Test func popupPolicies() {
        #expect(PopupPolicy.blockScripted.allows(isLink: true))
        #expect(!PopupPolicy.blockScripted.allows(isLink: false))
        #expect(!PopupPolicy.blockAll.allows(isLink: true))
        #expect(PopupPolicy.allow.allows(isLink: false))
        // Persisted in defaults.
        #expect(PopupPolicy.allCases.map(\.rawValue) == ["blockScripted", "blockAll", "allow"])
    }
}

// MARK: - Settings and notices

struct WebSettingsValueTests {
    @Test func protectionsDefaultToEverythingOn() {
        let defaults = WebProtections()
        #expect(defaults.popups == .blockScripted)
        #expect(defaults.guardsRedirects && defaults.blocksContent && defaults.upgradesToHTTPS)
        #expect(defaults.filterLists == Set(FilterList.allCases))
    }

    @Test func protectionsDecodeMissingKeysAsDefaults() throws {
        let decoded = try JSONDecoder().decode(WebProtections.self, from: Data(#"{"guardsRedirects":false}"#.utf8))
        var expected = WebProtections()
        expected.guardsRedirects = false
        #expect(decoded == expected)
    }

    @Test func siteSettingsDefaultsAndSummary() throws {
        var settings = WebSiteSettings()
        #expect(settings.isDefault)
        #expect(settings.summary.isEmpty)
        settings.popups = .allow
        settings.allowsJavaScript = false
        #expect(!settings.isDefault)
        #expect(settings.summary == "Pop-ups: Allow · No JavaScript")
        let decoded = try JSONDecoder().decode(WebSiteSettings.self, from: Data(#"{"lockdown":true}"#.utf8))
        #expect(decoded.lockdown && decoded.blocksContent && decoded.allowsJavaScript && decoded.popups == nil)
    }

    @Test func noticeMessages() {
        var notice = WebNotice(kind: .popup, tabID: UUID(), url: URL(string: "https://ads.evil/x"), site: "stream.example")
        #expect(notice.message == "Blocked pop-up to ads.evil")
        notice.count = 3
        #expect(notice.message == "3 pop-ups blocked to ads.evil")
        let blank = WebNotice(kind: .redirect, tabID: UUID(), url: nil, site: "stream.example")
        #expect(blank.message == "Blocked redirect")
    }
}

@MainActor
struct WebBrowserProtectionPersistenceTests {
    private let name = "WebProtectionTests-\(UUID().uuidString)"
    private var defaults: UserDefaults { UserDefaults(suiteName: name)! }

    @Test func protectionsPersist() {
        let browser = WebBrowser(defaults: defaults)
        browser.protections.popups = .blockAll
        browser.protections.filterLists.remove(.easyPrivacy)
        let reloaded = WebBrowser(defaults: defaults)
        #expect(reloaded.protections.popups == .blockAll)
        #expect(reloaded.protections.filterLists == [.easyList, .malware])
        defaults.removePersistentDomain(forName: name)
    }

    @Test func siteSettingsPersistAndDefaultsAreDropped() {
        let browser = WebBrowser(defaults: defaults)
        browser.updateSettings(for: "stream.example") { $0.popups = .blockAll }
        browser.updateSettings(for: "news.example") { $0.lockdown = true }
        #expect(WebBrowser(defaults: defaults).settings(for: "stream.example").popups == .blockAll)
        #expect(browser.popupPolicy(for: "stream.example") == .blockAll)
        #expect(browser.popupPolicy(for: "other.example") == .blockScripted)

        browser.resetSettings(for: "news.example")
        #expect(browser.siteSettings.keys.sorted() == ["stream.example"])
        #expect(WebBrowser(defaults: defaults).siteSettings.keys.sorted() == ["stream.example"])
        defaults.removePersistentDomain(forName: name)
    }

    @Test func tabBarVisibilityPersistsAndDefaultsToShown() {
        let browser = WebBrowser(defaults: defaults)
        #expect(browser.showsTabBar)
        browser.showsTabBar = false
        #expect(!WebBrowser(defaults: defaults).showsTabBar)
        browser.showsTabBar = true
        #expect(WebBrowser(defaults: defaults).showsTabBar)
        defaults.removePersistentDomain(forName: name)
    }

    @Test func noTabsBeforeStart() {
        let browser = WebBrowser(defaults: defaults)
        #expect(browser.tabs.isEmpty)
        #expect(browser.selectedTab == nil)
        #expect(!browser.hasPrivateTabs)
        browser.closeTab(UUID()) // no-op
        browser.reopenClosedTab()
        #expect(browser.tabs.isEmpty)
        defaults.removePersistentDomain(forName: name)
    }
}
