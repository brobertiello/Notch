import SwiftUI

/// Settings › Pages: which modules are on, the tab order on each side of the camera, and which
/// cards the Home page shows.
struct PagesSettingsPane: View {
    let registry: ModuleRegistry

    var body: some View {
        Form {
            Section {
                ForEach(registry.modules.filter { !$0.id.isFixedPage }, id: \.id) { module in
                    Toggle(isOn: Binding(get: { registry.isEnabled(module.id) },
                                         set: { registry.setEnabled(module.id, $0) })) {
                        ModuleLabel(module: module, detail: module.summary)
                    }
                }
            } header: {
                Text("Modules")
            } footer: {
                Text("Turning a module off removes its tab and Home card and stops everything it runs.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            TabOrderSection(registry: registry, side: .left, title: "Left of the camera")
            TabOrderSection(registry: registry, side: .right, title: "Right of the camera",
                            footer: "Home is always the first tab and Settings always the last. Within each side, top to bottom is left to right in the notch.")

            Section {
                let cards = homeCardModules
                if cards.isEmpty {
                    Text("No enabled module has a Home card.").foregroundStyle(.secondary)
                }
                ForEach(cards, id: \.id) { module in
                    Toggle(isOn: Binding(get: { registry.showsHomeCard(module.id) },
                                         set: { registry.setShowsHomeCard(module.id, $0) })) {
                        ModuleLabel(module: module, title: module.id == .home ? "Today" : module.title,
                                    detail: module.id == .home ? "Date, weather and your next event" : nil)
                    }
                }
            } header: {
                Text("Home cards")
            }
        }
        .formStyle(.grouped)
    }

    /// Enabled modules that provide a Home card; Home's own card is Today.
    private var homeCardModules: [any NotchModule] {
        registry.enabledModules.filter { $0.id != .settings && $0.homeCard() != nil }
    }
}

/// One side's tabs with move-earlier / move-later buttons.
private struct TabOrderSection: View {
    let registry: ModuleRegistry
    let side: TabSide
    let title: String
    var footer: String?

    var body: some View {
        let tabs = registry.tabs(on: side)
        Section {
            if tabs.isEmpty {
                Text("No tabs on this side.").foregroundStyle(.secondary)
            }
            ForEach(Array(tabs.enumerated()), id: \.element.id) { index, module in
                HStack {
                    ModuleLabel(module: module)
                    Spacer()
                    Button { move(module.id, by: -1) } label: {
                        Image(systemName: "chevron.up")
                    }
                    .disabled(index == 0)
                    .accessibilityLabel("Move \(module.title) earlier")
                    .help("Move earlier (further left)")
                    Button { move(module.id, by: 1) } label: {
                        Image(systemName: "chevron.down")
                    }
                    .disabled(index == tabs.count - 1)
                    .accessibilityLabel("Move \(module.title) later")
                    .help("Move later (further right)")
                }
                .buttonStyle(.borderless)
            }
        } header: {
            Text(title)
        } footer: {
            if let footer {
                Text(footer).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    /// `moveTab` steps over disabled modules too (they're hidden here), so keep stepping until
    /// the visible order actually changes or the tab can't move further.
    private func move(_ id: ModuleID, by offset: Int) {
        let before = registry.tabs(on: side).map(\.id)
        for _ in registry.modules.indices {
            registry.moveTab(id, by: offset)
            if registry.tabs(on: side).map(\.id) != before { return }
        }
    }
}

/// Icon + title (+ optional one-line detail) for a module row.
private struct ModuleLabel: View {
    let module: any NotchModule
    var title: String?
    var detail: String?

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(title ?? module.title)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: module.icon)
                .foregroundStyle(.secondary)
                .frame(width: 20)
        }
    }
}
