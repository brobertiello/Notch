import SwiftUI

/// Web page (SPEC §2.2 Web, Prototype `isWeb`): back / forward / reload, an address field
/// (plain words go to the search engine), Go, bookmark chips, then the live web view.
struct WebPage: View {
    let browser: WebBrowser

    /// What the user has typed into the address field. `nil` = not editing, so the field mirrors
    /// the live URL; once set it is kept (even if the page navigates) until submitted.
    @State private var draft: String?

    var body: some View {
        VStack(spacing: Theme.Spacing.md) {
            // Fullscreen (WebFullscreen) gives the whole page area to the web view.
            if !browser.isPageFullscreen {
                toolbar
                bookmarks
            }
            WebViewHost(browser: browser)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.Colors.surface)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.webView, style: .continuous))
                .accessibilityLabel(browser.title.isEmpty ? "Web page" : browser.title)
        }
        // The panel gives every page `Theme.Size.pageHeight`.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(Theme.Colors.textPrimary)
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

            TextField("Address", text: address,
                      prompt: Text("Search or enter address").foregroundStyle(Theme.Colors.textTertiary))
                .textFieldStyle(.plain)
                .font(Theme.Fonts.small)
                .foregroundStyle(Theme.Colors.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, Theme.Spacing.lg)
                .frame(height: Theme.Size.iconButton)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                    .fill(Theme.Colors.input))
                .onSubmit(submit)
                .accessibilityLabel("Address")

            Button("Go", action: submit)
                .buttonStyle(WebGoButtonStyle())
                .disabled(trimmedAddress.isEmpty)
                .accessibilityLabel("Go")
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

    // MARK: Bookmarks

    private var bookmarks: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.sm) {
                ForEach(browser.bookmarks) { bookmark in
                    let isSelected = Self.sameURL(bookmark.url, browser.urlString)
                    Button(bookmark.label) { navigate { browser.open(bookmark) } }
                        .buttonStyle(WebChipButtonStyle(isSelected: isSelected))
                        .help(bookmark.url)
                        .accessibilityLabel(bookmark.label)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityAction(named: "Remove bookmark") { browser.removeBookmark(bookmark) }
                        .contextMenu {
                            Button("Remove bookmark") { browser.removeBookmark(bookmark) }
                        }
                }
                Button { browser.addBookmarkForCurrentPage() } label: { Image(systemName: "plus") }
                    .buttonStyle(WebChipButtonStyle(isSelected: false))
                    .disabled(!canBookmarkCurrentPage)
                    .help("Bookmark this page")
                    .accessibilityLabel("Bookmark this page")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Bookmarks")
    }

    private var canBookmarkCurrentPage: Bool {
        !browser.urlString.isEmpty && !browser.bookmarks.contains { Self.sameURL($0.url, browser.urlString) }
    }

    /// WebKit adds a trailing "/" to bare hosts ("https://news.ycombinator.com/").
    private static func sameURL(_ a: String, _ b: String) -> Bool {
        func normalized(_ s: String) -> Substring {
            var s = Substring(s)
            while s.hasSuffix("/") { s = s.dropLast() }
            return s
        }
        return !b.isEmpty && normalized(a) == normalized(b)
    }
}

// MARK: Styles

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
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        configuration.label
            .font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
            .foregroundStyle(isEnabled ? Theme.Colors.textSecondary : Theme.Colors.textQuaternary)
            .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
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
            .padding(.horizontal, Theme.Size.webGoPaddingH)
            .frame(height: Theme.Size.iconButton)
            .background(shape.fill(Theme.Colors.chip))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(shape)
    }
}

/// Bookmark chip: selected = primary-text fill with on-accent text; others input fill.
private struct WebChipButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        WebChipButtonBody(configuration: configuration, isSelected: isSelected)
    }
}

private struct WebChipButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let isSelected: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(Theme.Fonts.caption)
            .foregroundStyle(isSelected ? Theme.Colors.textOnAccent
                             : isEnabled ? Theme.Colors.chipText : Theme.Colors.textQuaternary)
            .lineLimit(1)
            .padding(.vertical, Theme.Size.webChipPaddingV)
            .padding(.horizontal, Theme.Size.webChipPaddingH)
            .background(Capsule().fill(isSelected ? Theme.Colors.textPrimary : Theme.Colors.input))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}
