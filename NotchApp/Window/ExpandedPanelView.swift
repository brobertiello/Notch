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
                              indicator: module.tabIndicator) { model.select(module.id) }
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
                              indicator: module.tabIndicator) { model.select(module.id) }
                }
                // The gear opens the Settings window (there's no Settings page in the panel).
                SettingsButton { NotchCommands.openSettingsWindow() }
            }
            .frame(width: sideWidth, alignment: .trailing)
        }
        .clipped()
    }
}

struct TabButton: View {
    let title: String
    let isSelected: Bool
    var indicator: TabIndicator?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.sm) {
                Text(title)
                switch indicator {
                case .dot(let color):
                    Circle()
                        .fill(color)
                        .frame(width: Theme.Size.tabDot, height: Theme.Size.tabDot)
                        .accessibilityHidden(true)
                case .count(let count):
                    Text("\(count)")
                        .font(Theme.Fonts.ui(Theme.FontSize.micro, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.Colors.chipText)
                        .padding(.horizontal, Theme.Spacing.sm)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(isSelected ? Theme.Colors.dashedBorder : Theme.Colors.chip))
                case .symbol(let name):
                    Image(systemName: name)
                        .font(Theme.Fonts.ui(Theme.FontSize.micro))
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .accessibilityHidden(true)
                case nil:
                    EmptyView()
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
        .accessibilityLabel(accessibilityTitle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension TabButton {
    fileprivate var accessibilityTitle: String {
        switch indicator {
        case .dot: "\(title), active"
        case .count(let count): "\(title), \(count)"
        case .symbol: "\(title), playing"
        case nil: title
        }
    }
}

struct SettingsButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "slider.horizontal.3")
                .font(Theme.Fonts.ui(Theme.FontSize.body, weight: .medium))
                .foregroundStyle(Theme.Colors.textSecondary)
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Settings")
        .accessibilityLabel("Open Settings")
    }
}
