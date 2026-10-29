import SwiftUI

/// Settings › Web: search engine, protections, site exceptions, website data and bookmarks.
struct WebSettingsPane: View {
    @Bindable var browser: WebBrowser

    @State private var newLabel = ""
    @State private var newURL = ""
    /// nil until loaded.
    @State private var websiteData: [WebDataRecord]?

    var body: some View {
        Form {
            Section {
                Picker("Search engine", selection: $browser.searchEngine) {
                    ForEach(SearchEngine.allCases, id: \.self) { engine in
                        Text(engine.label).tag(engine)
                    }
                }
            } footer: {
                Text("Plain words typed in the address bar are searched with this engine.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            protectionsSection
            siteSettingsSection
            websiteDataSection

            Section("Bookmarks") {
                if browser.bookmarks.isEmpty {
                    Text("No bookmarks.").foregroundStyle(.secondary)
                }
                ForEach(browser.bookmarks) { bookmark in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(bookmark.label)
                            Text(bookmark.url)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Button { browser.removeBookmark(bookmark) } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(bookmark.label)")
                        .help("Remove bookmark")
                    }
                }
            }

            Section {
                TextField("Label", text: $newLabel, prompt: Text("Optional"))
                TextField("URL", text: $newURL, prompt: Text("example.com"))
                    .onSubmit(add)
                HStack {
                    if isDuplicate {
                        Text("Already bookmarked.").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Add Bookmark", action: add)
                        .disabled(resolvedURL == nil || isDuplicate)
                }
            } header: {
                Text("Add bookmark")
            }
        }
        .formStyle(.grouped)
        .task { await reloadWebsiteData() }
    }

    // MARK: Protections

    private var protectionsSection: some View {
        Section {
            Picker("Pop-ups", selection: $browser.protections.popups) {
                ForEach(PopupPolicy.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Toggle("Redirect guard", isOn: $browser.protections.guardsRedirects)
            Toggle("Block ads and trackers", isOn: $browser.protections.blocksContent)
            ForEach(FilterList.allCases, id: \.self) { list in
                Toggle(isOn: listBinding(list)) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(list.title)
                        Text(listCaption(list))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!browser.protections.blocksContent)
            }
            HStack {
                Text(WebFilterStatus.text(browser.contentBlocker))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Update Now") { browser.contentBlocker.updateNow() }
                    .disabled(browser.contentBlocker.status == .updating)
            }
            Toggle("Upgrade to HTTPS", isOn: $browser.protections.upgradesToHTTPS)
        } header: {
            Text("Protections")
        } footer: {
            Text("""
            Block Scripted lets links you click open in a new tab and blocks windows opened by scripts; \
            Block All also blocks links that open new windows. The redirect guard stops pages and their \
            embedded frames from sending the tab to another site without a link click. Blocked pop-ups \
            and redirects show a notice with a way through. Nothing is ever downloaded.
            """)
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    private func listBinding(_ list: FilterList) -> Binding<Bool> {
        Binding(get: { browser.protections.filterLists.contains(list) },
                set: { on in
                    if on { browser.protections.filterLists.insert(list) } else { browser.protections.filterLists.remove(list) }
                })
    }

    private func listCaption(_ list: FilterList) -> String {
        guard let count = browser.contentBlocker.ruleCounts[list] else { return list.summary }
        return "\(list.summary) · \(count.formatted()) rules"
    }

    // MARK: Site settings

    private var siteSettingsSection: some View {
        Section {
            if browser.siteSettings.isEmpty {
                Text("No site exceptions. Change a site's settings from the shield menu in the Web page.")
                    .foregroundStyle(.secondary)
            }
            ForEach(browser.siteSettings.keys.sorted(), id: \.self) { site in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(site)
                        Text(browser.settings(for: site).summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Reset") { browser.resetSettings(for: site) }
                        .buttonStyle(.borderless)
                        .help("Use the default protections on \(site)")
                }
            }
        } header: {
            Text("Site exceptions")
        }
    }

    // MARK: Website data

    private var websiteDataSection: some View {
        Section {
            HStack {
                ForEach(WebDataKind.allCases, id: \.self) { kind in
                    Button("Clear \(kind.label)") {
                        Task {
                            await browser.clearData(kind)
                            await reloadWebsiteData()
                        }
                    }
                }
            }
            if let websiteData {
                if websiteData.isEmpty {
                    Text("No website data stored.").foregroundStyle(.secondary)
                }
                ForEach(websiteData) { record in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(record.name)
                            Text(record.kinds.joined(separator: ", "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { Task {
                            await browser.removeData(for: record)
                            await reloadWebsiteData()
                        } } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove data for \(record.name)")
                        .help("Remove this site's cookies, cache and storage")
                    }
                }
            } else {
                ProgressView().controlSize(.small)
            }
        } header: {
            HStack {
                Text("Website data")
                Spacer()
                Button("Refresh") { Task { await reloadWebsiteData() } }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
        } footer: {
            Text("Cookies, cache and storage of regular tabs. Private tabs keep theirs in memory until the last one closes.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func reloadWebsiteData() async {
        websiteData = await browser.websiteData()
    }

    /// "example.com" → "https://example.com"; nil unless it has a host.
    private var resolvedURL: URL? {
        let text = newURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        let withScheme = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: withScheme), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host() != nil else { return nil }
        return url
    }

    private var isDuplicate: Bool {
        guard let url = resolvedURL?.absoluteString else { return false }
        return browser.bookmarks.contains { $0.url == url }
    }

    private func add() {
        guard let url = resolvedURL, !isDuplicate else { return }
        let label = newLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        browser.bookmarks.append(Bookmark(label: label.isEmpty ? (url.host() ?? url.absoluteString) : label,
                                          url: url.absoluteString))
        newLabel = ""
        newURL = ""
    }
}
