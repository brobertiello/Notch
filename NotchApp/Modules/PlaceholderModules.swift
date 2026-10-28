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
    private let milestone: String
    private(set) var isRunning = false

    init(id: ModuleID, title: String, icon: String, summary: String, tabSide: TabSide, milestone: String) {
        self.id = id
        self.title = title
        self.icon = icon
        self.summary = summary
        self.tabSide = tabSide
        self.milestone = milestone
    }

    func start() { isRunning = true }
    func stop() { isRunning = false }

    func pageView() -> AnyView {
        AnyView(Card { PlaceholderContent(icon: icon, title: title, detail: "Coming in \(milestone)") })
    }

    func homeCard() -> AnyView? {
        AnyView(Card { PlaceholderContent(icon: icon, title: title, detail: summary) })
    }

    /// Module order = tab order within each side (SPEC §2.1).
    static func all() -> [PlaceholderModule] {
        [
            PlaceholderModule(id: .media, title: "Media", icon: "music.note", summary: "Spotify, Apple Music, browser audio", tabSide: .left, milestone: "M3"),
            PlaceholderModule(id: .shelf, title: "Shelf", icon: "tray", summary: "Temporary file tray and AirDrop", tabSide: .left, milestone: "M4"),
            PlaceholderModule(id: .tools, title: "Tools", icon: "timer", summary: "Pomodoro, to-do, clipboard history", tabSide: .left, milestone: "M6"),
            PlaceholderModule(id: .agents, title: "Agents", icon: "sparkles", summary: "Claude Code sessions via hooks", tabSide: .right, milestone: "M7"),
            PlaceholderModule(id: .web, title: "Web", icon: "globe", summary: "Persistent mini browser", tabSide: .right, milestone: "M8"),
            PlaceholderModule(id: .mirror, title: "Mirror", icon: "camera", summary: "Camera preview", tabSide: .right, milestone: "M8"),
        ]
    }
}
