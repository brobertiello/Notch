import Foundation

/// One WebKit content-blocker rule (the JSON `WKContentRuleListStore` compiles).
struct ContentRule: Encodable, Equatable, Sendable {
    struct Trigger: Encodable, Equatable, Sendable {
        var urlFilter: String
        var isCaseSensitive: Bool?
        var resourceType: [String]?
        var loadType: [String]?
        var ifDomain: [String]?
        var unlessDomain: [String]?

        enum CodingKeys: String, CodingKey {
            case urlFilter = "url-filter"
            case isCaseSensitive = "url-filter-is-case-sensitive"
            case resourceType = "resource-type"
            case loadType = "load-type"
            case ifDomain = "if-domain"
            case unlessDomain = "unless-domain"
        }
    }

    struct Action: Encodable, Equatable, Sendable {
        var type: String
        var selector: String?
    }

    var trigger: Trigger
    var action: Action

    static let block = "block"
    static let hide = "css-display-none"
    static let ignorePrevious = "ignore-previous-rules"
}

/// Turns Adblock Plus–syntax filter lists (EasyList, EasyPrivacy, URLhaus) into WebKit
/// content-blocker rules. Pure — tested.
///
/// Covers what WebKit can express: URL rules with resource-type, party and domain options,
/// `@@` exceptions, `$document` allowlisting, and `##` element hiding. Scriptlets, redirects,
/// regex rules, procedural cosmetics and the other extended options are skipped (counted).
enum FilterListConverter {
    /// Bump when the conversion changes, so already-compiled lists are rebuilt.
    static let version = 2

    /// Order matters to WebKit: `ignore-previous-rules` only undoes rules listed before it.
    struct Result: Equatable, Sendable {
        var blocks: [ContentRule] = []
        var hides: [ContentRule] = []
        var exceptions: [ContentRule] = []
        var skipped = 0

        var rules: [ContentRule] { blocks + hides + exceptions }
    }

    /// Selectors per `css-display-none` rule for generic hiding (one rule per group keeps the
    /// list small; WebKit matches them as one selector list).
    static let selectorsPerRule = 100

    static func convert(_ text: String) -> Result {
        var result = Result()
        var genericSelectors: [String] = []
        // Domain-scoped hiding grouped by its domain set, so each set becomes one rule.
        var scoped: [DomainScope: [String]] = [:]
        var scopedOrder: [DomainScope] = []

        text.enumerateLines { raw, _ in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("!") || line.hasPrefix("[") || line.hasPrefix("#") && !line.hasPrefix("##") {
                return
            }
            if let cosmetic = Cosmetic(line) {
                switch cosmetic {
                case .unsupported:
                    result.skipped += 1
                case .hide(let scope, let selector):
                    if scope.isGeneric {
                        genericSelectors.append(selector)
                    } else {
                        if scoped[scope] == nil { scopedOrder.append(scope) }
                        scoped[scope, default: []].append(selector)
                    }
                }
                return
            }
            guard let rule = networkRule(line) else {
                result.skipped += 1
                return
            }
            if rule.action.type == ContentRule.ignorePrevious {
                result.exceptions.append(rule)
            } else {
                result.blocks.append(rule)
            }
        }

        for start in stride(from: 0, to: genericSelectors.count, by: selectorsPerRule) {
            let group = genericSelectors[start..<min(start + selectorsPerRule, genericSelectors.count)]
            result.hides.append(ContentRule(trigger: .init(urlFilter: ".*"),
                                            action: .init(type: ContentRule.hide, selector: group.joined(separator: ", "))))
        }
        for scope in scopedOrder {
            let selectors = scoped[scope] ?? []
            for start in stride(from: 0, to: selectors.count, by: selectorsPerRule) {
                let group = selectors[start..<min(start + selectorsPerRule, selectors.count)]
                var trigger = ContentRule.Trigger(urlFilter: ".*")
                if scope.included.isEmpty {
                    trigger.unlessDomain = scope.excluded
                } else {
                    trigger.ifDomain = scope.included
                }
                result.hides.append(ContentRule(trigger: trigger,
                                                action: .init(type: ContentRule.hide, selector: group.joined(separator: ", "))))
            }
        }
        return result
    }

    static func json(_ rules: [ContentRule]) throws -> String {
        let data = try JSONEncoder().encode(rules)
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Network rules

    /// WebKit resource types (the classic set every supported macOS accepts).
    static let allResourceTypes = ["document", "image", "style-sheet", "script", "font", "raw", "svg-document", "media"]

    private static let resourceTypes: [String: String] = [
        "script": "script", "image": "image", "stylesheet": "style-sheet", "css": "style-sheet",
        "font": "font", "media": "media", "object": "media",
        "xmlhttprequest": "raw", "xhr": "raw", "websocket": "raw", "ping": "raw", "beacon": "raw", "other": "raw",
        "subdocument": "document", "frame": "document", "document": "document", "doc": "document",
        "popup": "popup",
    ]

    /// Options that change nothing WebKit can act on; the rule is kept.
    private static let ignoredOptions: Set<String> = ["important", "all", "ghide", "generichide"]

    static func networkRule(_ line: String) -> ContentRule? {
        var body = Substring(line)
        let isException = body.hasPrefix("@@")
        if isException { body = body.dropFirst(2) }

        var pattern = body
        var options: [Substring] = []
        if let dollar = body.lastIndex(of: "$") {
            let tail = body[body.index(after: dollar)...]
            let parts = tail.split(separator: ",", omittingEmptySubsequences: false)
            if !parts.isEmpty, parts.allSatisfy(isOptionToken) {
                pattern = body[..<dollar]
                options = parts
            }
        }
        // Regex rules (/…/) use syntax WebKit's matcher doesn't have.
        if pattern.count > 1, pattern.hasPrefix("/"), pattern.hasSuffix("/") { return nil }

        var trigger = ContentRule.Trigger(urlFilter: "")
        var included: [String] = []
        var excluded: [String] = []
        var types: Set<String> = []
        var excludedTypes: Set<String> = []
        var wholePage = false

        for option in options {
            let lower = option.lowercased()
            let negated = lower.hasPrefix("~")
            let name = negated ? String(lower.dropFirst()) : lower
            if name.hasPrefix("domain=") || name.hasPrefix("from=") {
                guard !negated else { return nil }
                let value = name[name.index(after: name.firstIndex(of: "=")!)...]
                for entry in value.split(separator: "|") {
                    if entry.hasPrefix("~") {
                        if let domain = webKitDomain(entry.dropFirst()) { excluded.append(domain) }
                    } else if let domain = webKitDomain(entry) {
                        included.append(domain)
                    }
                }
                // Every positive domain was unusable: keeping the rule would widen it to all sites.
                if included.isEmpty, value.split(separator: "|").contains(where: { !$0.hasPrefix("~") }) { return nil }
                continue
            }
            switch name {
            case "third-party", "3p":
                trigger.loadType = [negated ? "first-party" : "third-party"]
            case "first-party", "1p":
                trigger.loadType = [negated ? "third-party" : "first-party"]
            case "match-case":
                trigger.isCaseSensitive = negated ? nil : true
            case _ where ignoredOptions.contains(name):
                continue
            case "document" where isException && !negated, "doc" where isException && !negated:
                wholePage = true
            default:
                guard let type = resourceTypes[name] else { return nil }
                if negated { excludedTypes.insert(type) } else { types.insert(type) }
            }
        }

        if wholePage {
            // @@||example.com^$document: everything on example.com's pages is allowed.
            guard isException, let domain = plainDomain(pattern) else { return nil }
            return ContentRule(trigger: .init(urlFilter: ".*", ifDomain: [domain]),
                               action: .init(type: ContentRule.ignorePrevious))
        }

        if !types.isEmpty {
            trigger.resourceType = types.sorted()
        } else if !excludedTypes.isEmpty {
            let remaining = allResourceTypes.filter { !excludedTypes.contains($0) }
            guard !remaining.isEmpty else { return nil }
            trigger.resourceType = remaining
        }
        if !included.isEmpty {
            trigger.ifDomain = included
        } else if !excluded.isEmpty {
            trigger.unlessDomain = excluded
        }

        guard let filter = urlFilter(pattern, caseSensitive: trigger.isCaseSensitive == true) else { return nil }
        // A pattern matching every URL ("*", "$script") is only safe scoped to some sites.
        if filter == ".*", trigger.ifDomain == nil, !isException { return nil }
        trigger.urlFilter = filter
        return ContentRule(trigger: trigger, action: .init(type: isException ? ContentRule.ignorePrevious : ContentRule.block))
    }

    private static func isOptionToken(_ token: Substring) -> Bool {
        guard !token.isEmpty else { return false }
        let name = token.prefix { $0 != "=" }
        return name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "~" || $0 == "_") }
    }

    /// ABP pattern → WebKit `url-filter` regex. nil for non-ASCII patterns.
    static func urlFilter(_ pattern: Substring, caseSensitive: Bool = false) -> String? {
        var p = pattern
        var regex = ""
        if p.hasPrefix("||") {
            regex = "^[^:]+:(//)?([^/]+\\.)?"
            p = p.dropFirst(2)
        } else if p.hasPrefix("|") {
            regex = "^"
            p = p.dropFirst()
        }
        var anchoredEnd = false
        if p.hasSuffix("|") {
            anchoredEnd = true
            p = p.dropLast()
        }
        // WebKit puts at least "/" after the host, so a separator always has something to match.
        let separator = caseSensitive ? "[^a-zA-Z0-9_.%-]" : "[^a-z0-9_.%-]"
        for character in p {
            switch character {
            case "*": regex += ".*"
            case "^": regex += separator
            case ".", "+", "?", "(", ")", "[", "]", "{", "}", "\\", "$", "|":
                regex += "\\" + String(character)
            default:
                guard character.isASCII, !character.isWhitespace else { return nil }
                regex += String(character)
            }
        }
        if anchoredEnd { regex += "$" }
        while regex.hasPrefix(".*") { regex.removeFirst(2) }
        while regex.hasSuffix(".*") { regex.removeLast(2) }
        return regex.isEmpty ? ".*" : regex
    }

    /// "||example.com^" → "*example.com"; nil when the pattern is more than a domain.
    private static func plainDomain(_ pattern: Substring) -> String? {
        guard pattern.hasPrefix("||") else { return nil }
        var domain = pattern.dropFirst(2)
        if domain.hasSuffix("^") { domain = domain.dropLast() }
        return webKitDomain(domain)
    }

    /// A filter-list domain as WebKit's `if-domain` wants it: lowercase ASCII, "*" prefix so
    /// subdomains match too. Entity domains ("example.*") have no WebKit equivalent.
    static func webKitDomain(_ entry: Substring) -> String? {
        let domain = entry.lowercased()
        guard !domain.isEmpty, !domain.hasSuffix(".*"),
              domain.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) else { return nil }
        return "*" + domain
    }

    // MARK: Element hiding

    struct DomainScope: Hashable, Sendable {
        var included: [String]
        var excluded: [String]
        var isGeneric: Bool { included.isEmpty && excluded.isEmpty }
    }

    enum Cosmetic: Equatable {
        case hide(DomainScope, String)
        case unsupported

        /// nil when the line isn't a cosmetic rule at all.
        init?(_ line: String) {
            // Extended syntaxes: hiding exceptions, procedural, CSS-injection and scriptlet rules.
            if ["#@#", "#?#", "#@?#", "#$#", "#@$#", "#%#", "#@%#"].contains(where: line.contains) {
                self = .unsupported
                return
            }
            guard let separator = line.range(of: "##") else {
                // HTML filters: "example.com$$script[…]".
                if let html = line.range(of: "$$") ?? line.range(of: "$@$"), !line[..<html.lowerBound].contains("/") {
                    self = .unsupported
                    return
                }
                return nil
            }
            let selector = line[separator.upperBound...].trimmingCharacters(in: .whitespaces)
            guard FilterListConverter.isSupportedSelector(selector) else {
                self = .unsupported
                return
            }
            var included: [String] = []
            var excluded: [String] = []
            let domains = line[..<separator.lowerBound]
            for entry in domains.split(separator: ",") {
                let trimmed = entry.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("~") {
                    if let domain = FilterListConverter.webKitDomain(Substring(trimmed.dropFirst())) { excluded.append(domain) }
                } else if let domain = FilterListConverter.webKitDomain(Substring(trimmed)) {
                    included.append(domain)
                } else {
                    // An entity or malformed domain: hiding on the rest is still right.
                    continue
                }
            }
            // Positive domains that were all unusable would turn this into a generic rule.
            if included.isEmpty, domains.split(separator: ",").contains(where: { !$0.hasPrefix("~") }) {
                self = .unsupported
                return
            }
            self = .hide(DomainScope(included: included, excluded: excluded), selector)
        }
    }

    /// Procedural pseudo-classes and other syntax a plain CSS selector parser rejects — one
    /// invalid selector in a group would void the whole group.
    private static let unsupportedSelectorParts = [
        ":-abp-", ":has-text(", ":contains(", ":xpath(", ":upward(", ":remove(", ":style(", ":matches-",
        ":min-text-length(", ":watch-attr(", ":others(", ":nth-ancestor(", ":if(", ":if-not(", ":has(",
        ":remove-attr(", ":remove-class(", "+js(", "{", "}", "\\",
    ]

    static func isSupportedSelector(_ selector: String) -> Bool {
        guard !selector.isEmpty, !selector.hasPrefix("+js"), !selector.hasPrefix("^"),
              selector.allSatisfy({ $0.isASCII && !$0.isNewline }) else { return false }
        let lower = selector.lowercased()
        return !unsupportedSelectorParts.contains { lower.contains($0) }
    }
}
