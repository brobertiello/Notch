import SwiftUI

/// Root of the full Settings window (SPEC §2.2 Settings, M9). A normal macOS window, so it uses
/// native controls and system styling rather than the notch panel's Theme tokens.
struct SettingsView: View {
    let settings: SettingsStore
    let registry: ModuleRegistry
    let permissions: PermissionsStatus
    @Bindable var navigation: SettingsNavigation

    private var selection: SettingsSection? {
        get { navigation.selection }
        nonmutating set { navigation.selection = newValue }
    }

    /// Modules with their own pane, in registration order; Home first (it's always enabled).
    private var modulePanes: [any NotchModule] {
        registry.modules.filter { $0.id != .settings && registry.isEnabled($0.id) }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $navigation.selection) {
                Section {
                    sidebarRow(.general)
                    sidebarRow(.appearance)
                    sidebarRow(.pages)
                }
                Section("Modules") {
                    ForEach(modulePanes, id: \.id) { module in
                        Label(module.title, systemImage: module.icon).tag(SettingsSection.module(module.id))
                    }
                }
                Section {
                    sidebarRow(.permissions)
                    sidebarRow(.shortcuts)
                    sidebarRow(.about)
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            detail
                .navigationTitle(title(for: selection ?? .general))
        }
        // A module turned off in Pages takes its pane with it.
        .onChange(of: modulePanes.map(\.id)) { _, ids in
            if case .module(let id) = selection, !ids.contains(id) { selection = .pages }
        }
    }

    private func sidebarRow(_ section: SettingsSection) -> some View {
        Label(title(for: section), systemImage: section.icon).tag(section)
    }

    private func title(for section: SettingsSection) -> String {
        if case .module(let id) = section { return registry.module(id)?.title ?? id.rawValue.capitalized }
        return section.title
    }

    @ViewBuilder private var detail: some View {
        switch selection ?? .general {
        case .general:
            GeneralSettingsPane(settings: settings)
        case .appearance:
            AppearanceSettingsPane(settings: settings)
        case .pages:
            PagesSettingsPane(registry: registry)
        case .module(let id):
            modulePane(id)
        case .permissions:
            PermissionsSettingsPane(permissions: permissions)
        case .shortcuts:
            ShortcutsSettingsPane(settings: settings)
        case .about:
            AboutSettingsPane()
        }
    }

    @ViewBuilder private func modulePane(_ id: ModuleID) -> some View {
        let module = registry.module(id)
        if let home = module as? HomeModule {
            HomeSettingsPane(weather: home.weather)
        } else if let media = module as? MediaModule {
            MediaSettingsPane(controller: media.controller)
        } else if let shelf = module as? ShelfModule {
            ShelfSettingsPane(module: shelf)
        } else if let tools = module as? ToolsModule {
            ToolsSettingsPane(clipboard: tools.clipboard, todos: tools.todos)
        } else if let web = module as? WebModule {
            WebSettingsPane(browser: web.browser)
        } else if let agents = module as? AgentsModule {
            AgentsSettingsPane(module: agents)
        } else if let mirror = module as? MirrorModule {
            MirrorSettingsPane(camera: mirror.camera)
        } else {
            ContentUnavailableView("No settings", systemImage: "slider.horizontal.3")
        }
    }
}

/// The window's selected pane; the controller sets it to open on a given pane.
@MainActor
@Observable
final class SettingsNavigation {
    var selection: SettingsSection? = .general
}

enum SettingsSection: Hashable {
    case general, appearance, pages, module(ModuleID), permissions, shortcuts, about

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .pages: "Pages"
        case .module(let id): id.rawValue.capitalized
        case .permissions: "Permissions"
        case .shortcuts: "Shortcuts"
        case .about: "About"
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .pages: "rectangle.3.group"
        case .module: "puzzlepiece.extension"
        case .permissions: "lock.shield"
        case .shortcuts: "keyboard"
        case .about: "info.circle"
        }
    }
}
