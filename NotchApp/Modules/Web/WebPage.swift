import SwiftUI

/// Web page (SPEC §2.2 Web). One toolbar row — back / forward / reload, the address field
/// (plain words go to the search engine), Go, then the bookmarks, protections and tabs menus —
/// a slim tab strip while two or more tabs are open (unless hidden from the tabs menu), and the
/// page below taking everything
/// else. The loading bar and the blocked pop-up / redirect toast float over the page instead of
/// taking rows of their own.
struct WebPage: View {
    let browser: WebBrowser

    /// What the user has typed into the address field. `nil` = not editing, so the field mirrors
    /// the live URL; once set it is kept (even if the page navigates) until submitted.
    @State private var draft: String?
    /// The Find bar's text; nil while it's hidden.
    @State private var findText: String?

    var body: some View {
        VStack(spacing: Theme.Spacing.sm) {
            // Fullscreen (WebFullscreen) gives the whole page area to the web view.
            if !browser.isPageFullscreen {
                toolbar
                if browser.showsTabBar && browser.tabs.count > 1 {
                    WebTabStrip(browser: browser)
                }
            }
            viewport
        }
        // The panel gives every page `Theme.Size.pageHeight`.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(Theme.Colors.textPrimary)
        .onChange(of: browser.selectedTabID) {
            draft = nil
            findText = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: NotchCommands.page)) { note in
            guard let command = note.object as? PageCommand else { return }
            perform(command)
        }
    }

    private func perform(_ command: PageCommand) {
        switch command {
        case .find: findText = findText ?? ""
        case .findNext, .findPrevious:
            guard let text = findText, !text.isEmpty else { findText = findText ?? ""; return }
            Task { _ = await browser.find(text, backwards: command == .findPrevious) }
        case .zoomIn: browser.zoom(by: 1)
        case .zoomOut: browser.zoom(by: -1)
        case .actualSize: browser.zoom(by: 0)
        default: break
        }
    }

    // MARK: Viewport

    private var viewport: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.webView, style: .continuous)
        return ZStack(alignment: .bottom) {
            WebViewHost(browser: browser)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel(browser.title.isEmpty ? "Web page" : browser.title)

            if let tab = browser.selectedTab, tab.isBlank {
                WebStartView(browser: browser, isPrivate: tab.isPrivate)
            }

            VStack(spacing: Theme.Spacing.sm) {
                if let download = browser.downloads.current {
                    WebDownloadToast(item: download, downloads: browser.downloads)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if let notice = browser.notice, notice.tabID == browser.selectedTabID {
                    WebNoticeToast(notice: notice, browser: browser)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(Theme.Size.webNoticeInset)
        }
        .overlay(alignment: .top) {
            if let tab = browser.selectedTab, tab.isLoading {
                WebProgressBar(progress: tab.progress)
            }
        }
        .overlay(alignment: .topTrailing) {
            if findText != nil {
                WebFindBar(browser: browser, text: $findText)
                    .padding(Theme.Size.webNoticeInset)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .background(Theme.Colors.surface)
        .clipShape(shape)
        .animation(Theme.Motion.switchAnimation, value: browser.notice)
        .animation(Theme.Motion.switchAnimation, value: browser.downloads.current)
        .animation(Theme.Motion.switchAnimation, value: findText == nil)
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Button { navigate(browser.goBack) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(WebIconButtonStyle())
                .disabled(!browser.canGoBack)
                .help("Back")
                .accessibilityLabel("Back")

            Button { navigate(browser.goForward) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(WebIconButtonStyle())
                .disabled(!browser.canGoForward)
                .help("Forward")
                .accessibilityLabel("Forward")

            if browser.isLoading {
                Button { browser.stopLoading() } label: { Image(systemName: "xmark") }
                    .buttonStyle(WebIconButtonStyle())
                    .help("Stop loading")
                    .accessibilityLabel("Stop loading")
            } else {
                Button { navigate(browser.reload) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(WebIconButtonStyle())
                    .disabled(browser.urlString.isEmpty)
                    .help("Reload")
                    .accessibilityLabel("Reload")
            }

            addressField

            if let tab = browser.selectedTab, let media = tab.media, media.hasVideo {
                Button { browser.togglePictureInPicture(in: tab) } label: {
                    Image(systemName: media.isPictureInPicture ? "pip.exit" : "pip.enter")
                }
                .buttonStyle(WebIconButtonStyle())
                .help(media.isPictureInPicture ? "Back from Picture in Picture" : "Picture in Picture")
                .accessibilityLabel(media.isPictureInPicture ? "Back from Picture in Picture" : "Picture in Picture")
            }

            // The page tools as one grouped control.
            HStack(spacing: 0) {
                WebBookmarksMenu(browser: browser, navigate: navigate)
                groupDivider
                WebPageMenu(browser: browser, find: { perform(.find) })
                groupDivider
                WebProtectionsMenu(browser: browser)
                groupDivider
                WebTabsMenu(browser: browser)
            }
            .padding(.horizontal, 2)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(Theme.Colors.surface))
        }
    }

    private var groupDivider: some View {
        Rectangle()
            .fill(Theme.Colors.divider)
            .frame(width: 1, height: Theme.Size.iconButton / 2.2)
            .accessibilityHidden(true)
    }

    private var addressField: some View {
        let isPrivate = browser.selectedTab?.isPrivate == true
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        return HStack(spacing: Theme.Spacing.sm) {
            if let glyph = addressGlyph {
                Image(systemName: glyph.symbol)
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(glyph.color)
                    .help(glyph.help)
                    .accessibilityLabel(glyph.help)
            }
            TextField("Address", text: address,
                      prompt: Text(isPrivate ? "Private · search or enter address" : "Search or enter address")
                        .foregroundStyle(isPrivate ? Theme.Colors.webPrivateText : Theme.Colors.textTertiary))
                .textFieldStyle(.plain)
                .font(Theme.Fonts.small)
                .foregroundStyle(Theme.Colors.textPrimary)
                .lineLimit(1)
                .onSubmit(submit)
                .accessibilityLabel("Address")
            Button("Go", action: submit)
                .buttonStyle(WebGoButtonStyle())
                .disabled(trimmedAddress.isEmpty)
                .accessibilityLabel("Go")
            if browser.currentZoom != 1 {
                Button(WebZoom.label(browser.currentZoom)) { browser.zoom(by: 0) }
                    .buttonStyle(.plain)
                    .font(Theme.Fonts.mono(Theme.FontSize.caption))
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .help("Page zoom — click for actual size")
                    .accessibilityLabel("Zoom \(WebZoom.label(browser.currentZoom)), reset")
            }
        }
        .padding(.leading, Theme.Spacing.lg)
        .padding(.trailing, Theme.Spacing.xs)
        .frame(height: Theme.Size.iconButton)
        .background(shape.fill(isPrivate ? Theme.Colors.webPrivateBg : Theme.Colors.input))
        .overlay { if isPrivate { shape.strokeBorder(Theme.Colors.webPrivateBorder) } }
    }

    /// Private tab, or the connection's security while showing a page.
    private var addressGlyph: (symbol: String, color: Color, help: String)? {
        if browser.selectedTab?.isPrivate == true {
            return ("eye.slash", Theme.Colors.webPrivateText, "Private tab")
        }
        guard draft == nil, let scheme = URL(string: browser.urlString)?.scheme?.lowercased() else { return nil }
        switch scheme {
        case "https": return ("lock.fill", Theme.Colors.textTertiary, "Secure connection")
        case "http": return ("lock.slash", Theme.Colors.statusNeedsYou, "Not secure")
        default: return nil
        }
    }

    /// The live URL while not editing; the user's text once they start typing.
    private var address: Binding<String> {
        Binding(
            get: { draft ?? browser.urlString },
            set: { newValue in
                // Ignore no-op writes (focus changes) so the field keeps following the live URL.
                if newValue != (draft ?? browser.urlString) { draft = newValue }
            }
        )
    }

    private var trimmedAddress: String {
        (draft ?? browser.urlString).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func submit() {
        let text = trimmedAddress
        draft = nil
        browser.go(text)
    }

    /// Toolbar and bookmark navigation drops any half-typed address so the field follows the page.
    private func navigate(_ action: () -> Void) {
        draft = nil
        action()
    }
}

// MARK: - Menus

/// Bookmarks: open one, bookmark or un-bookmark this page, remove others.
private struct WebBookmarksMenu: View {
    let browser: WebBrowser
    let navigate: (() -> Void) -> Void

    var body: some View {
        Menu {
            ForEach(browser.bookmarks) { bookmark in
                Button { navigate { browser.open(bookmark) } } label: {
                    if WebPageURL.same(bookmark.url, browser.urlString) {
                        Label(bookmark.label, systemImage: "checkmark")
                    } else {
                        Text(bookmark.label)
                    }
                }
                .help(bookmark.url)
            }
            if !browser.bookmarks.isEmpty { Divider() }
            if let current = currentBookmark {
                Button("Remove Bookmark for This Page") { browser.removeBookmark(current) }
            } else {
                Button("Bookmark This Page") { browser.addBookmarkForCurrentPage() }
                    .disabled(browser.urlString.isEmpty)
            }
            if !browser.bookmarks.isEmpty {
                Menu("Remove Bookmark") {
                    ForEach(browser.bookmarks) { bookmark in
                        Button(bookmark.label) { browser.removeBookmark(bookmark) }
                    }
                }
            }
        } label: {
            WebIconFace { Image(systemName: currentBookmark == nil ? "bookmark" : "bookmark.fill") }
        }
        .webMenuStyle()
        .help("Bookmarks")
        .accessibilityLabel("Bookmarks")
    }

    private var currentBookmark: Bookmark? {
        browser.bookmarks.first { WebPageURL.same($0.url, browser.urlString) }
    }
}

/// The page itself: find, zoom (remembered per site), the phone version of the site.
private struct WebPageMenu: View {
    let browser: WebBrowser
    let find: () -> Void

    var body: some View {
        Menu {
            Button("Find in Page…  ⌘F", action: find)
                .disabled(browser.urlString.isEmpty)
            Divider()
            Section("Zoom · \(WebZoom.label(browser.currentZoom))") {
                Button("Zoom In  ⌘+") { browser.zoom(by: 1) }
                    .disabled(browser.currentZoom >= (WebZoom.levels.last ?? 1))
                Button("Zoom Out  ⌘−") { browser.zoom(by: -1) }
                    .disabled(browser.currentZoom <= (WebZoom.levels.first ?? 1))
                Button("Actual Size  ⌘0") { browser.zoom(by: 0) }
                    .disabled(browser.currentZoom == 1)
            }
            .disabled(browser.currentSite == nil)
            if let site = browser.currentSite {
                Divider()
                Toggle("Mobile Site", isOn: Binding(get: { browser.settings(for: site).mobile },
                                                    set: { on in browser.updateSettings(for: site) { $0.mobile = on } }))
                    .help("Ask \(site) for its phone version")
            }
        } label: {
            WebIconFace { Image(systemName: "doc.text.magnifyingglass") }
        }
        .webMenuStyle()
        .help("Find, zoom and mobile site")
        .accessibilityLabel("Page options")
    }
}

/// Find in page: searches as you type; Return / ⌘G next, ⇧Return / ⇧⌘G previous.
private struct WebFindBar: View {
    let browser: WebBrowser
    @Binding var text: String?
    @State private var notFound = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.textTertiary)
            TextField("Find", text: Binding(get: { text ?? "" }, set: { text = $0 }), prompt: Text("Find in page"))
                .textFieldStyle(.plain)
                .font(Theme.Fonts.small)
                .frame(width: Theme.Size.webFindFieldWidth)
                .focused($focused)
                .onSubmit {
                    // Return finds the next match and keeps typing in the bar.
                    (NSApp.keyWindow as? NotchPanel)?.returnKeepsTextInput = true
                    search(backwards: NSEvent.modifierFlags.contains(.shift))
                }
                .accessibilityLabel("Find in page")
            if notFound {
                Text("Not found")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.statusNeedsYou)
            }
            Button { search(backwards: true) } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.plain)
                .help("Previous match (⇧⌘G)")
                .accessibilityLabel("Previous match")
            Button { search(backwards: false) } label: { Image(systemName: "chevron.down") }
                .buttonStyle(.plain)
                .help("Next match (⌘G)")
                .accessibilityLabel("Next match")
            Button {
                browser.endFind()
                text = nil
            } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .help("Close")
                .accessibilityLabel("Close find")
        }
        .font(Theme.Fonts.caption.weight(.semibold))
        .foregroundStyle(Theme.Colors.textSecondary)
        .padding(.vertical, Theme.Size.webNoticePaddingV)
        .padding(.horizontal, Theme.Size.webNoticePaddingH)
        .background(Capsule().fill(Theme.Colors.surfaceRaised))
        .overlay(Capsule().strokeBorder(Theme.Colors.dashedBorder))
        .onAppear {
            // Typing goes straight to the bar.
            NotchPanel.beginTextInputInVisiblePanel()
            focused = true
        }
        .onChange(of: text) { search(backwards: false) }
    }

    private func search(backwards: Bool) {
        guard let query = text, !query.isEmpty else {
            notFound = false
            return
        }
        Task {
            let found = await browser.find(query, backwards: backwards)
            if text == query { notFound = !found }
        }
    }
}

/// A download: the question (Save to Shelf / Cancel), its progress, then where it went.
private struct WebDownloadToast: View {
    let item: WebDownloadItem
    let downloads: WebDownloads

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            Image(systemName: icon)
                .font(Theme.Fonts.small)
                .foregroundStyle(item.status == .blocked ? Theme.Colors.statusNeedsYou : Theme.Colors.accent)
            Text(item.message)
                .font(Theme.Fonts.small)
                .lineLimit(1)
                .truncationMode(.middle)
            switch item.status {
            case .asking:
                Button("Save to Shelf") { downloads.accept() }
                    .buttonStyle(WebChipButtonStyle())
                Button("Cancel") { downloads.decline() }
                    .buttonStyle(WebChipButtonStyle())
            case .downloading(let fraction):
                ProgressLine(fraction: fraction, height: Theme.Size.webProgressHeight * 2, fill: Theme.Colors.statusWorking)
                    .frame(width: Theme.Size.webDownloadProgressWidth)
            default:
                Button { downloads.dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .font(Theme.Fonts.caption.weight(.semibold))
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .help("Dismiss")
                    .accessibilityLabel("Dismiss")
            }
        }
        .padding(.vertical, Theme.Size.webNoticePaddingV)
        .padding(.horizontal, Theme.Size.webNoticePaddingH)
        .background(Capsule().fill(Theme.Colors.surfaceRaised))
        .overlay(Capsule().strokeBorder(Theme.Colors.dashedBorder))
        .accessibilityElement(children: .contain)
    }

    private var icon: String {
        switch item.status {
        case .asking: "arrow.down.circle"
        case .downloading: "arrow.down.circle.dotted"
        case .saved: "tray.and.arrow.down.fill"
        case .blocked: "xmark.shield.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }
}

/// Protections and privacy: this site's exceptions, the browser-wide switches, filter lists and
/// clearing website data.
private struct WebProtectionsMenu: View {
    @Bindable var browser: WebBrowser

    var body: some View {
        Menu {
            if let site = browser.currentSite {
                Section(site) {
                    Toggle("Block Ads & Trackers", isOn: siteBinding(site, \.blocksContent))
                        .disabled(!browser.protections.blocksContent)
                    Picker("Pop-ups", selection: popupBinding(site)) {
                        Text("Default (\(browser.protections.popups.label))").tag(PopupPolicy?.none)
                        ForEach(PopupPolicy.allCases, id: \.self) { Text($0.label).tag(PopupPolicy?.some($0)) }
                    }
                    Toggle("Allow Redirects", isOn: siteBinding(site, \.allowsRedirects))
                        .disabled(!browser.protections.guardsRedirects)
                    Toggle("JavaScript", isOn: siteBinding(site, \.allowsJavaScript))
                    Toggle("Lockdown Mode", isOn: siteBinding(site, \.lockdown))
                    if browser.selectedTab?.isPrivate != true {
                        Button("Clear Data for \(site)") { Task { await browser.clearData(forSite: site) } }
                    }
                    if !browser.settings(for: site).isDefault {
                        Button("Reset Site Settings") { browser.resetSettings(for: site) }
                    }
                }
            }

            Section("Everywhere") {
                Picker("Pop-ups", selection: $browser.protections.popups) {
                    ForEach(PopupPolicy.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Redirect Guard", isOn: $browser.protections.guardsRedirects)
                Toggle("Block Ads & Trackers", isOn: $browser.protections.blocksContent)
                Menu("Filter Lists") {
                    ForEach(FilterList.allCases, id: \.self) { list in
                        Toggle("\(list.title) — \(list.summary)", isOn: listBinding(list))
                    }
                    Divider()
                    Button(browser.contentBlocker.status == .updating ? "Updating…" : "Update Now") {
                        browser.contentBlocker.updateNow()
                    }
                    .disabled(browser.contentBlocker.status == .updating)
                    Text(WebFilterStatus.text(browser.contentBlocker))
                }
                Toggle("Upgrade to HTTPS", isOn: $browser.protections.upgradesToHTTPS)
            }

            Menu("Blocked This Session") {
                if browser.blockedLog.isEmpty {
                    Text("Nothing blocked yet")
                } else {
                    ForEach(browser.blockedLog) { entry in
                        Button(WebBlockedLogLabel.text(entry)) { browser.follow(entry) }
                            .disabled(entry.url == nil)
                            .help(entry.url?.absoluteString ?? "A blank window")
                    }
                    Divider()
                    Button("Clear List") { browser.clearBlockedLog() }
                }
            }
            Menu("Clear Browsing Data") {
                ForEach(WebDataKind.allCases, id: \.self) { kind in
                    Button(kind.label) { Task { await browser.clearData(kind) } }
                }
                if browser.hasPrivateTabs {
                    Divider()
                    Button("Close Private Tabs") { browser.closePrivateTabs() }
                }
            }
            Divider()
            Button("Web Settings…") { NotchCommands.openSettingsWindow(module: .web) }
        } label: {
            WebIconFace { Image(systemName: isProtected ? "checkmark.shield" : "shield.slash") }
        }
        .webMenuStyle()
        .help("Protections and privacy")
        .accessibilityLabel("Protections and privacy")
    }

    private var isProtected: Bool {
        browser.protections.blocksContent && browser.settings(for: browser.currentSite).blocksContent
    }

    private func siteBinding(_ site: String, _ keyPath: WritableKeyPath<WebSiteSettings, Bool>) -> Binding<Bool> {
        Binding(get: { browser.settings(for: site)[keyPath: keyPath] },
                set: { value in browser.updateSettings(for: site) { $0[keyPath: keyPath] = value } })
    }

    private func popupBinding(_ site: String) -> Binding<PopupPolicy?> {
        Binding(get: { browser.settings(for: site).popups },
                set: { value in browser.updateSettings(for: site) { $0.popups = value } })
    }

    private func listBinding(_ list: FilterList) -> Binding<Bool> {
        Binding(get: { browser.protections.filterLists.contains(list) },
                set: { on in
                    if on { browser.protections.filterLists.insert(list) } else { browser.protections.filterLists.remove(list) }
                })
    }
}

/// "Pop-up · ads.example.com — from site.com, 2 min ago" for the blocked log.
enum WebBlockedLogLabel {
    static func text(_ entry: WebNotice, now: Date = Date()) -> String {
        let kind = entry.kind == .popup ? "Pop-up" : "Redirect"
        let target = entry.url?.host() ?? "blank window"
        let from = entry.site.isEmpty ? "" : " — from \(entry.site)"
        return "\(kind) · \(target)\(from), \(entry.blockedAt.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))"
    }
}

/// "Updated 2 hours ago", "Updating…" or the last error.
enum WebFilterStatus {
    @MainActor
    static func text(_ blocker: ContentBlocker) -> String {
        switch blocker.status {
        case .updating: return "Updating filter lists…"
        case .failed(let message): return message
        case .idle:
            guard let date = blocker.lastUpdated else { return "Not downloaded yet" }
            return "Updated " + date.formatted(.relative(presentation: .named))
        }
    }
}

/// Tabs: switch, open (private), reopen, close, show or hide the tab bar. The count shows on
/// the button.
private struct WebTabsMenu: View {
    @Bindable var browser: WebBrowser

    var body: some View {
        Menu {
            Section {
                ForEach(browser.tabs) { tab in
                    Button { browser.select(tab.id) } label: {
                        if tab.id == browser.selectedTabID {
                            Label(tab.displayTitle, systemImage: "checkmark")
                        } else if tab.isPrivate {
                            Label(tab.displayTitle, systemImage: "eye.slash")
                        } else {
                            Text(tab.displayTitle)
                        }
                    }
                }
            }
            Button("New Tab") { browser.newTab() }
            Button("New Private Tab") { browser.newTab(isPrivate: true) }
            Button("Reopen Closed Tab") { browser.reopenClosedTab() }
                .disabled(browser.recentlyClosed.isEmpty)
            Divider()
            if let id = browser.selectedTabID {
                Button("Close Tab") { browser.closeTab(id) }
                Button("Close Other Tabs") { browser.closeOtherTabs(keeping: id) }
                    .disabled(browser.tabs.count < 2)
            }
            if browser.hasPrivateTabs {
                Button("Close Private Tabs") { browser.closePrivateTabs() }
            }
            Divider()
            Toggle("Show Tab Bar", isOn: $browser.showsTabBar)
        } label: {
            WebIconFace {
                Text("\(browser.tabs.count)")
                    .font(Theme.Fonts.caption.weight(.semibold))
                    .monospacedDigit()
                    .frame(width: Theme.Size.webTabCountBox, height: Theme.Size.webTabCountBox)
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control / 2, style: .continuous)
                        .strokeBorder(lineWidth: 1.5))
            }
        }
        .webMenuStyle()
        .help("Tabs")
        .accessibilityLabel("Tabs, \(browser.tabs.count) open")
    }
}

// MARK: - Tab strip

/// Equal-width tab pills (shown with two or more tabs); scrolls once they reach the minimum width.
private struct WebTabStrip: View {
    let browser: WebBrowser

    var body: some View {
        HStack(spacing: Theme.Size.webTabGap) {
            GeometryReader { proxy in
                let count = CGFloat(browser.tabs.count)
                let fitted = (proxy.size.width - Theme.Size.webTabGap * (count - 1)) / count
                let width = min(Theme.Size.webTabMaxWidth, max(Theme.Size.webTabMinWidth, fitted))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Size.webTabGap) {
                        ForEach(browser.tabs) { tab in
                            WebTabPill(tab: tab, browser: browser, isSelected: tab.id == browser.selectedTabID)
                                .frame(width: width)
                        }
                    }
                }
            }
            Button { browser.newTab() } label: { Image(systemName: "plus") }
                .buttonStyle(WebSmallIconButtonStyle())
                .help("New tab")
                .accessibilityLabel("New tab")
        }
        .frame(height: Theme.Size.webTabHeight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tabs")
    }
}

private struct WebTabPill: View {
    let tab: WebTab
    let browser: WebBrowser
    let isSelected: Bool
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        HStack(spacing: Theme.Spacing.xs) {
            if tab.isPrivate {
                Image(systemName: "eye.slash")
                    .font(Theme.Fonts.ui(Theme.FontSize.micro))
                    .foregroundStyle(Theme.Colors.webPrivateText)
            }
            if let media = tab.media, media.isPlaying {
                // Playing: click to mute or unmute this tab.
                Button { browser.toggleMute(in: tab) } label: {
                    Image(systemName: media.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                }
                .buttonStyle(.plain)
                .font(Theme.Fonts.ui(Theme.FontSize.micro))
                .foregroundStyle(Theme.Colors.textTertiary)
                .help(media.isMuted ? "Unmute tab" : "Mute tab")
                .accessibilityLabel(media.isMuted ? "Unmute \(tab.displayTitle)" : "Mute \(tab.displayTitle)")
            }
            Text(tab.displayTitle)
                .font(Theme.Fonts.caption)
                .foregroundStyle(isSelected ? Theme.Colors.textPrimary : Theme.Colors.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if isSelected || isHovered {
                Button { browser.closeTab(tab.id) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .font(Theme.Fonts.ui(Theme.FontSize.micro).weight(.semibold))
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .help("Close tab")
                    .accessibilityLabel("Close \(tab.displayTitle)")
            }
        }
        .padding(.horizontal, Theme.Size.webTabPaddingH)
        .frame(maxHeight: .infinity)
        .background(shape.fill(fill))
        .overlay { if tab.isPrivate && isSelected { shape.strokeBorder(Theme.Colors.webPrivateBorder) } }
        .contentShape(shape)
        .onTapGesture { browser.select(tab.id) }
        .onHover { isHovered = $0 }
        .help(tab.urlString)
        .contextMenu {
            Button("Close Tab") { browser.closeTab(tab.id) }
            Button("Close Other Tabs") { browser.closeOtherTabs(keeping: tab.id) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var fill: Color {
        if isSelected { return tab.isPrivate ? Theme.Colors.webPrivateBg : Theme.Colors.chip }
        return isHovered ? Theme.Colors.input : .clear
    }
}

// MARK: - Overlays

/// Thin loading bar along the top of the page.
private struct WebProgressBar: View {
    let progress: Double

    var body: some View {
        GeometryReader { proxy in
            Rectangle()
                .fill(Theme.Colors.statusWorking)
                .frame(width: proxy.size.width * max(0.05, progress))
        }
        .frame(height: Theme.Size.webProgressHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A blocked pop-up or redirect, with the way through.
private struct WebNoticeToast: View {
    let notice: WebNotice
    let browser: WebBrowser

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            Image(systemName: "hand.raised.fill")
                .font(Theme.Fonts.small)
                .foregroundStyle(Theme.Colors.accent)
            Text(notice.message)
                .font(Theme.Fonts.small)
                .lineLimit(1)
                .truncationMode(.middle)
            if notice.url != nil {
                Button(notice.kind == .popup ? "Open" : "Follow") { browser.followNotice() }
                    .buttonStyle(WebChipButtonStyle())
            }
            if !notice.site.isEmpty {
                Button("Always Allow") { browser.allowNoticeSite() }
                    .buttonStyle(WebChipButtonStyle())
                    .help("Always allow \(notice.kind == .popup ? "pop-ups" : "redirects") on \(notice.site)")
            }
            Button { browser.dismissNotice() } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .font(Theme.Fonts.caption.weight(.semibold))
                .foregroundStyle(Theme.Colors.textTertiary)
                .help("Dismiss")
                .accessibilityLabel("Dismiss")
        }
        .padding(.vertical, Theme.Size.webNoticePaddingV)
        .padding(.horizontal, Theme.Size.webNoticePaddingH)
        .background(Capsule().fill(Theme.Colors.surfaceRaised))
        .overlay(Capsule().strokeBorder(Theme.Colors.dashedBorder))
        .accessibilityElement(children: .contain)
    }
}

/// A blank tab: bookmarks as tiles (private tabs say what private means).
private struct WebStartView: View {
    let browser: WebBrowser
    let isPrivate: Bool

    var body: some View {
        VStack(spacing: Theme.Spacing.xl) {
            if isPrivate {
                VStack(spacing: Theme.Spacing.xs) {
                    Label("Private Tab", systemImage: "eye.slash")
                        .font(Theme.Fonts.ui(Theme.FontSize.section, weight: .semibold))
                        .foregroundStyle(Theme.Colors.webPrivateText)
                    Text("Its cookies, cache and storage are thrown away when the last private tab closes.")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.Colors.textTertiary)
                }
            }
            if browser.bookmarks.isEmpty && !isPrivate {
                Text("Search or enter an address above. Bookmarked pages show up here.")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Theme.Size.webStartTileWidth), spacing: Theme.Spacing.sm)],
                      spacing: Theme.Spacing.sm) {
                ForEach(browser.bookmarks) { bookmark in
                    Button { browser.open(bookmark) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(bookmark.label)
                                .font(Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold))
                                .foregroundStyle(Theme.Colors.textPrimary)
                            Text(URL(string: bookmark.url)?.host() ?? bookmark.url)
                                .font(Theme.Fonts.caption)
                                .foregroundStyle(Theme.Colors.textTertiary)
                        }
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Theme.Spacing.md)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                            .fill(Theme.Colors.input))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(bookmark.url)
                }
            }
        }
        .frame(maxWidth: Theme.Size.webStartMaxWidth)
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Colors.surface)
    }
}

/// WebKit adds a trailing "/" to bare hosts ("https://news.ycombinator.com/").
enum WebPageURL {
    static func same(_ a: String, _ b: String) -> Bool {
        func normalized(_ s: String) -> Substring {
            var s = Substring(s)
            while s.hasSuffix("/") { s = s.dropLast() }
            return s
        }
        return !b.isEmpty && normalized(a) == normalized(b)
    }
}

// MARK: - Styles

private extension View {
    /// Toolbar menus: the label is the whole look (a `Menu` takes no button style).
    func webMenuStyle() -> some View {
        menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
    }
}

/// 32 pt square toolbar button; disabled = quaternary glyph, pressed = chip background.
private struct WebIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        WebIconButtonBody(configuration: configuration)
    }
}

private struct WebIconButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        WebIconFace(isEnabled: isEnabled, isPressed: configuration.isPressed) { configuration.label }
    }
}

/// The toolbar buttons' look, shared with the menus.
private struct WebIconFace<Label: View>: View {
    var isEnabled = true
    var isPressed = false
    @ViewBuilder let label: Label

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        label
            .font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
            .foregroundStyle(isEnabled ? Theme.Colors.textSecondary : Theme.Colors.textQuaternary)
            .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
            .background(shape.fill(isPressed ? Theme.Colors.chip : .clear))
            .contentShape(shape)
    }
}

/// The tab strip's "+": as tall as a tab pill.
private struct WebSmallIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        configuration.label
            .font(Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold))
            .foregroundStyle(Theme.Colors.textSecondary)
            .frame(width: Theme.Size.webTabHeight, height: Theme.Size.webTabHeight)
            .background(shape.fill(configuration.isPressed ? Theme.Colors.chip : .clear))
            .contentShape(shape)
    }
}

/// "Go": chip-filled rounded rect, as tall as the address field.
private struct WebGoButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        WebGoButtonBody(configuration: configuration)
    }
}

private struct WebGoButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        configuration.label
            .font(Theme.Fonts.small)
            .foregroundStyle(isEnabled ? Theme.Colors.textPrimary : Theme.Colors.textQuaternary)
            .lineLimit(1)
            .padding(.horizontal, Theme.Size.webGoPaddingH * 0.7)
            .frame(height: Theme.Size.iconButton - Theme.Spacing.md)
            .background(shape.fill(Theme.Colors.chip))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(shape)
    }
}

/// Toast actions: small chip-filled capsules.
private struct WebChipButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Fonts.ui(Theme.FontSize.caption, weight: .semibold))
            .foregroundStyle(Theme.Colors.chipText)
            .lineLimit(1)
            .padding(.vertical, Theme.Spacing.xs)
            .padding(.horizontal, Theme.Spacing.md)
            .background(Capsule().fill(Theme.Colors.chip))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}
