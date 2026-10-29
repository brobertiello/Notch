import Foundation
import WebKit

/// A site: the registrable part of a host ("www.news.bbc.co.uk" → "bbc.co.uk"). A heuristic
/// rather than the public-suffix list: the last two labels, or three under a two-letter country
/// code whose second level is a common one ("co.uk", "com.au"). Pure — tested.
enum WebSite {
    private static let secondLevels: Set<String> = [
        "co", "com", "net", "org", "gov", "edu", "ac", "or", "ne", "go", "gob", "mil", "nic", "ltd", "plc", "sch",
    ]

    static func key(forHost host: String) -> String {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".[]"))
        // IP literals are their own site.
        if host.contains(":") || host.split(separator: ".").allSatisfy({ Int($0) != nil }) { return host }
        let labels = host.split(separator: ".")
        guard labels.count > 2 else { return host }
        let tld = labels[labels.count - 1]
        let second = labels[labels.count - 2]
        let take = tld.count == 2 && secondLevels.contains(String(second)) ? 3 : 2
        return labels.suffix(take).joined(separator: ".")
    }

    /// nil for URLs without a host (about:blank, data:, blob:).
    static func key(for url: URL?) -> String? {
        guard let host = url?.host(), !host.isEmpty else { return nil }
        return key(forHost: host)
    }

    static func isWeb(_ url: URL?) -> Bool {
        guard let scheme = url?.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }
}

/// Which new windows a page may open.
enum PopupPolicy: String, CaseIterable, Codable, Sendable {
    /// Links the user clicks open in a new tab; script-opened windows are blocked.
    case blockScripted
    /// Every new window is blocked, links with target="_blank" included (click-jacking overlays).
    case blockAll
    case allow

    var label: String {
        switch self {
        case .blockScripted: "Block Scripted"
        case .blockAll: "Block All"
        case .allow: "Allow"
        }
    }

    /// `isLink`: an `<a target="_blank">` the user activated in the page's main frame.
    func allows(isLink: Bool) -> Bool {
        switch self {
        case .blockScripted: isLink
        case .blockAll: false
        case .allow: true
        }
    }
}

/// Stops pages from sending the tab to another site behind the user's back: script-driven
/// navigations (ad click handlers, timed redirects) and anything an embedded frame starts.
/// Pure — tested.
enum RedirectGuard {
    struct Navigation {
        /// The page the tab is on.
        var from: URL?
        var to: URL?
        var type: WKNavigationType
        /// Started by an iframe (ads) rather than the page itself.
        var fromSubframe: Bool
        /// Part of a navigation the user started: typed, bookmark, reload, a followed notice.
        var isTrusted: Bool
    }

    static func blocks(_ navigation: Navigation) -> Bool {
        guard !navigation.isTrusted, WebSite.isWeb(navigation.from), WebSite.isWeb(navigation.to) else { return false }
        guard WebSite.key(for: navigation.from) != WebSite.key(for: navigation.to) else { return false }
        if navigation.fromSubframe { return true }
        switch navigation.type {
        case .linkActivated, .formSubmitted, .formResubmitted, .backForward, .reload: return false
        default: return true
        }
    }
}

/// Browser-wide protection switches (Settings › Web and the shield menu).
struct WebProtections: Codable, Equatable, Sendable {
    var popups = PopupPolicy.blockScripted
    var guardsRedirects = true
    var blocksContent = true
    var filterLists: Set<FilterList> = Set(FilterList.allCases)
    /// Try HTTPS first for every address, falling back to HTTP (macOS 15.2+).
    var upgradesToHTTPS = true

    init() {}

    // Tolerates missing keys so new switches don't reset the saved ones.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = WebProtections()
        popups = (try? container.decode(PopupPolicy.self, forKey: .popups)) ?? defaults.popups
        guardsRedirects = (try? container.decode(Bool.self, forKey: .guardsRedirects)) ?? defaults.guardsRedirects
        blocksContent = (try? container.decode(Bool.self, forKey: .blocksContent)) ?? defaults.blocksContent
        filterLists = (try? container.decode(Set<FilterList>.self, forKey: .filterLists)) ?? defaults.filterLists
        upgradesToHTTPS = (try? container.decode(Bool.self, forKey: .upgradesToHTTPS)) ?? defaults.upgradesToHTTPS
    }
}

/// One site's exceptions to the browser-wide protections. Sites with only defaults aren't stored.
struct WebSiteSettings: Codable, Equatable, Sendable {
    /// nil = the browser-wide policy.
    var popups: PopupPolicy?
    var allowsRedirects = false
    var blocksContent = true
    var allowsJavaScript = true
    /// WebKit's Lockdown Mode for this site's pages: no JIT, fewer web fonts and APIs.
    var lockdown = false

    var isDefault: Bool { self == WebSiteSettings() }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = WebSiteSettings()
        popups = try? container.decodeIfPresent(PopupPolicy.self, forKey: .popups)
        allowsRedirects = (try? container.decode(Bool.self, forKey: .allowsRedirects)) ?? defaults.allowsRedirects
        blocksContent = (try? container.decode(Bool.self, forKey: .blocksContent)) ?? defaults.blocksContent
        allowsJavaScript = (try? container.decode(Bool.self, forKey: .allowsJavaScript)) ?? defaults.allowsJavaScript
        lockdown = (try? container.decode(Bool.self, forKey: .lockdown)) ?? defaults.lockdown
    }

    /// Short description for the settings list ("Pop-ups allowed · No JavaScript").
    var summary: String {
        var parts: [String] = []
        if let popups { parts.append("Pop-ups: \(popups.label)") }
        if allowsRedirects { parts.append("Redirects allowed") }
        if !blocksContent { parts.append("Ads allowed") }
        if !allowsJavaScript { parts.append("No JavaScript") }
        if lockdown { parts.append("Lockdown") }
        return parts.joined(separator: " · ")
    }
}

/// A blocked pop-up or redirect, shown as a toast over the page with a way through.
struct WebNotice: Identifiable, Equatable {
    enum Kind: Equatable { case popup, redirect }

    let id = UUID()
    let kind: Kind
    let tabID: UUID
    /// Where it wanted to go (nil: a script-written blank window).
    var url: URL?
    /// The site that tried it, for "Always allow on …".
    let site: String
    var count = 1

    var message: String {
        let what = kind == .popup ? "pop-up" : "redirect"
        let plural = count > 1 ? "\(count) \(what)s blocked" : "Blocked \(what)"
        guard let host = url?.host() else { return plural }
        return "\(plural) to \(host)"
    }
}
