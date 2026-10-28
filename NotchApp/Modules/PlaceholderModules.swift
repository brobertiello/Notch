import SwiftUI
import os

/// Stand-in modules so tabs, Home cards, Settings switches and start/stop wiring are real
/// from M2 on. Each is replaced by its real module in its milestone (see docs/BUILD_PLAN.md).
@MainActor
final class PlaceholderModule: NotchModule {
    let id: ModuleID
    let title: String
    let icon: String
    let summary: String
    let tabSide: TabSide
    let homeCardSpan: Int
    /// SPEC §2.2 gives only Pomodoro (Tools) and Claude agents a Home card.
    private let hasHomeCard: Bool
    private let milestone: String
    private(set) var isRunning = false

    init(id: ModuleID, title: String, icon: String, summary: String, tabSide: TabSide, milestone: String,
         hasHomeCard: Bool = false, homeCardSpan: Int = 1) {
        self.id = id
        self.title = title
        self.icon = icon
        self.summary = summary
        self.tabSide = tabSide
        self.milestone = milestone
        self.hasHomeCard = hasHomeCard
        self.homeCardSpan = homeCardSpan
    }

    func start() { isRunning = true }
    func stop() { isRunning = false }

    func pageView() -> AnyView {
        AnyView(Card { PlaceholderContent(icon: icon, title: title, detail: "Coming in \(milestone)") })
    }

    func homeCard() -> AnyView? {
        guard hasHomeCard else { return nil }
        return AnyView(Card { PlaceholderContent(icon: icon, title: title, detail: "Coming in \(milestone)") })
    }

    /// Module order = tab order within each side (SPEC §2.1); real modules come first in AppDelegate.
    static func all() -> [PlaceholderModule] {
        [
            PlaceholderModule(id: .tools, title: "Tools", icon: "timer", summary: "Pomodoro, to-do, clipboard history", tabSide: .left, milestone: "M6",
                              hasHomeCard: true),
            PlaceholderModule(id: .agents, title: "Agents", icon: "sparkles", summary: "Claude Code sessions via hooks", tabSide: .right, milestone: "M7",
                              hasHomeCard: true, homeCardSpan: 2),
            PlaceholderModule(id: .web, title: "Web", icon: "globe", summary: "Persistent mini browser", tabSide: .right, milestone: "M8"),
            PlaceholderModule(id: .mirror, title: "Mirror", icon: "camera", summary: "Camera preview", tabSide: .right, milestone: "M8"),
        ]
    }
}
