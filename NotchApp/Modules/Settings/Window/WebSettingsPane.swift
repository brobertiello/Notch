import SwiftUI

/// Settings › Web: search engine and bookmarks.
struct WebSettingsPane: View {
    @Bindable var browser: WebBrowser

    @State private var newLabel = ""
    @State private var newURL = ""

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
