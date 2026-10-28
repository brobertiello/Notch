import SwiftUI

/// Expanded panel: header with tabs split around the camera housing, then the page.
struct ExpandedPanelView: View {
    let model: NotchViewModel

    var body: some View {
        VStack(spacing: Theme.Spacing.md) {
            PanelHeader(model: model)
                .frame(height: NotchLayout.headerHeight(notchSize: model.geometry.notchSize))
            page
                .frame(maxWidth: .infinity)
                .frame(height: Theme.Size.pageHeight, alignment: .top)
        }
        .padding(.horizontal, Theme.Size.panelPaddingSides)
        .padding(.bottom, Theme.Size.panelPaddingBottom)
        .foregroundStyle(Theme.Colors.textPrimary)
    }

    @ViewBuilder private var page: some View {
        switch model.visibleTab {
        case .home:
            HomePage(registry: model.registry)
        case .settings:
            SettingsPage(registry: model.registry, settings: model.settings)
        default:
            if let module = model.registry.module(model.visibleTab) {
                module.pageView()
            }
        }
    }
}

struct PanelHeader: View {
    let model: NotchViewModel

    var body: some View {
        let registry = model.registry
        let sideWidth = NotchLayout.headerSideWidth(notchWidth: model.geometry.notchSize.width)

        HStack(spacing: 0) {
            HStack(spacing: Theme.Size.tabGap) {
                TabButton(title: "Home", isSelected: model.visibleTab == .home) { model.select(.home) }
                ForEach(registry.tabs(on: .left), id: \.id) { module in
                    TabButton(title: module.title, isSelected: model.visibleTab == module.id,
                              showsDot: module.needsAttention) { model.select(module.id) }
                }
            }
            .frame(width: sideWidth, alignment: .leading)

            // Clicking the notch itself (the camera housing) closes the panel again.
            Color.clear
                .frame(width: model.geometry.notchSize.width)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { model.notchClicked() }
                .accessibilityElement()
                .accessibilityLabel("Close")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { model.close() }

            HStack(spacing: Theme.Size.tabGap) {
                ForEach(registry.tabs(on: .right), id: \.id) { module in
                    TabButton(title: module.title, isSelected: model.visibleTab == module.id,
                              showsDot: module.needsAttention) { model.select(module.id) }
                }
                SettingsButton(isSelected: model.visibleTab == .settings) { model.select(.settings) }
            }
            .frame(width: sideWidth, alignment: .trailing)
        }
        .clipped()
    }
}

struct TabButton: View {
    let title: String
    let isSelected: Bool
    var showsDot = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.sm) {
                Text(title)
                if showsDot {
                    Circle()
                        .fill(Theme.Colors.statusNeedsYou)
                        .frame(width: Theme.Size.tabDot, height: Theme.Size.tabDot)
                        .accessibilityHidden(true)
                }
            }
            .font(Theme.Fonts.ui(Theme.FontSize.tab, weight: isSelected ? .semibold : .regular))
            .foregroundStyle(isSelected ? Theme.Colors.textEmphasis : Theme.Colors.textSecondary)
            .padding(.vertical, Theme.Size.tabPaddingV)
            .padding(.horizontal, Theme.Size.tabPaddingH)
            .background(Capsule().fill(isSelected ? Theme.Colors.chip : Color.clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showsDot ? "\(title), needs attention" : title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct SettingsButton: View {
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "slider.horizontal.3")
                .font(Theme.Fonts.ui(Theme.FontSize.body, weight: .medium))
                .foregroundStyle(isSelected ? Theme.Colors.textEmphasis : Theme.Colors.textSecondary)
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                .background(Circle().fill(isSelected ? Theme.Colors.chip : Color.clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
