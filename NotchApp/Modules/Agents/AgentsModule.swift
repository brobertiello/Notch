import SwiftUI
import os

/// Claude Code sessions via hooks (SPEC §2.2 Agents): session list, permission card with
/// Allow/Deny from the notch, needs-you and done ears (SPEC §1.1, priorities 1 and 2).
@MainActor
@Observable
final class AgentsModule: NotchModule {
    let id = ModuleID.agents
    let title = "Agents"
    let icon = "sparkles"
    let summary = "Claude Code sessions via hooks"
    let tabSide = TabSide.right
    let homeCardSpan = 2

    let store = AgentStore()
    @ObservationIgnored private let limitsWatcher = ClaudeLimitsWatcher()
    var needsAttention: Bool { store.needsAttention }
    var activity: ModuleActivity? {
        let count = store.sessions.count
        return ModuleActivity(detail: "Listening on localhost · \(count == 1 ? "1 session" : "\(count) sessions")", level: .idle)
    }

    static let installHint = "Install the Claude Code hooks in Settings"

    @ObservationIgnored private let activityCenter: ActivityCenter
    @ObservationIgnored private var server: HookServer?
    @ObservationIgnored private var pendingLoop: ObservationLoop?
    @ObservationIgnored private var publishedRequests: Set<UUID> = []
    @ObservationIgnored private var limitsLoop: ObservationLoop?
    @ObservationIgnored private var announcedLimits: Set<String> = []

    init(activityCenter: ActivityCenter) {
        self.activityCenter = activityCenter
        store.onDone = { [weak self] session, summary in self?.showDone(session, summary: summary) }
        limitsWatcher.onLimits = { [weak self] in self?.store.setLimits($0) }
    }

    func start() {
        refreshInstallState()
        do {
            try ClaudeLimitsMod.write()
        } catch {
            Logger.agents.error("Writing the limits mod failed: \(error.localizedDescription)")
        }
        limitsWatcher.start()
        do {
            try HookInstaller.writeBridge()
            let server = HookServer { [weak self] request, responder in
                self?.store.handle(request, responder: responder)
            }
            try server.start()
            self.server = server
        } catch {
            Logger.agents.error("Agents couldn't start: \(error.localizedDescription)")
        }
        pendingLoop = ObservationLoop(read: { [weak self] in _ = self?.store.pending }) { [weak self] in
            self?.syncPermissionActivities()
        }
        limitsLoop = ObservationLoop(read: { [weak self] in _ = self?.store.limits }) { [weak self] in
            self?.warnAboutLimits()
        }
    }

    /// Disabled: stop listening (the bridge then no-ops, Claude behaves as if Notch weren't
    /// there) and hand every held request back to Claude's own prompt.
    func stop() {
        pendingLoop?.cancel()
        pendingLoop = nil
        limitsLoop?.cancel()
        limitsLoop = nil
        limitsWatcher.stop()
        activityCenter.retract(id: Self.limitsActivityID)
        store.releaseAll()
        server?.stop()
        server = nil
        for id in publishedRequests { activityCenter.retract(id: Self.activityID(id)) }
        publishedRequests = []
    }

    func pageView() -> AnyView { AnyView(AgentsPage(store: store, installHint: Self.installHint)) }
    func homeCard() -> AnyView? { AnyView(AgentsHomeCard(store: store, installHint: Self.installHint)) }

    // MARK: Live activities

    private static let limitsActivityID = "agents.limits"

    /// 80 % and 95 % of the 5-hour or weekly limit: a notice in the closed notch, once per window.
    private func warnAboutLimits() {
        guard let limits = store.limits, let warning = LimitWarnings.due(limits, announced: announcedLimits).max(by: { $0.percent < $1.percent }) else { return }
        LimitWarnings.due(limits, announced: announcedLimits).forEach { announcedLimits.insert($0.key) }
        let title = warning.window == .fiveHour ? "5-hour limit" : "Weekly limit"
        let detail = AgentText.resets(warning.resetsAt).map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Claude usage"
        let notice = Notice(icon: "gauge.with.dots.needle.67percent",
                            tint: warning.threshold >= 95 ? Theme.Colors.statusFailed : Theme.Colors.statusNeedsYou,
                            title: title, value: { _ in AgentText.percent(warning.percent) }, detail: { _ in detail },
                            level: warning.percent / 100)
        activityCenter.publish(.notice(notice, id: Self.limitsActivityID, kind: .alert, moduleID: .agents,
                                       expiresAt: Date().addingTimeInterval(Theme.Motion.alertDisplay)) { [weak self] in
            self?.activityCenter.retract(id: Self.limitsActivityID)
        })
    }

    private static func activityID(_ id: UUID) -> String { "agents.permission.\(id.uuidString)" }

    private func syncPermissionActivities() {
        let current = Set(store.pending.map(\.id))
        for id in publishedRequests.subtracting(current) { activityCenter.retract(id: Self.activityID(id)) }
        for request in store.pending where !publishedRequests.contains(request.id) {
            let name = store.session(request.sessionID)?.name ?? "Claude"
            activityCenter.publish(LiveActivity(
                id: Self.activityID(request.id), kind: .agentNeedsPermission, moduleID: .agents,
                width: Theme.Size.closedWidthAgentNeedsYou,
                leftEar: AnyView(AgentPermissionEarLeft(request: request, sessionName: name)),
                rightEar: AnyView(AgentPermissionEarRight(request: request, store: store)),
                peek: AnyView(AgentPermissionPeek(request: request, store: store, sessionName: name))
            ))
        }
        publishedRequests = current
    }

    private func showDone(_ session: AgentSession, summary: String) {
        activityCenter.publish(LiveActivity(
            id: "agents.done.\(session.id)", kind: .agentDone, moduleID: .agents,
            expiresAt: Date().addingTimeInterval(Theme.Motion.agentDoneDisplay),
            width: Theme.Size.closedWidthAgentDone,
            leftEar: AnyView(AgentDoneEarLeft(sessionName: session.name, asked: session.status == .asked)),
            rightEar: AnyView(AgentDoneEarRight(summary: session.status == .asked ? (session.question ?? summary) : summary)),
            peek: AnyView(AgentDonePeek(session: session, store: store))
        ))
    }

    // MARK: Hook installation (owner-approved diff; backup first — CLAUDE.md)

    func refreshInstallState() {
        let text = (try? String(contentsOf: HookInstaller.settingsURL(), encoding: .utf8)) ?? ""
        store.hooksInstalled = HookInstaller.isInstalled(settingsText: text, bridge: HookInstaller.bridgeURL())
        store.hooksMissing = store.hooksInstalled
            ? HookInstaller.missingEvents(settingsText: text, bridge: HookInstaller.bridgeURL())
                + (HookInstaller.pluginDirMissing(settingsText: text, directory: ClaudeLimitsMod.directory()) ? ["the plan-limits mod"] : [])
            : []
    }

    /// Current and proposed `settings.json`, for showing the diff before installing.
    func installPreview(includeStatusLine: Bool) throws -> (current: String, proposed: String) {
        let current = (try? String(contentsOf: HookInstaller.settingsURL(), encoding: .utf8)) ?? ""
        return (current, try HookInstaller.merged(settingsText: current, bridge: HookInstaller.bridgeURL(), includeStatusLine: includeStatusLine,
                                                  modDirectory: ClaudeLimitsMod.directory()))
    }

    /// Backs up and writes the merged settings. Returns the backup location.
    @discardableResult
    func installHooks(includeStatusLine: Bool) throws -> URL? {
        try HookInstaller.writeBridge()
        let (current, proposed) = try installPreview(includeStatusLine: includeStatusLine)
        guard proposed != current else { return nil }
        let backup = try HookInstaller.write(proposed)
        refreshInstallState()
        Logger.agents.notice("Installed Claude Code hooks; backup at \(backup?.path ?? "none", privacy: .public)")
        return backup
    }

    /// Removes only Notch's entries (backup first).
    @discardableResult
    func removeHooks() throws -> URL? {
        let current = (try? String(contentsOf: HookInstaller.settingsURL(), encoding: .utf8)) ?? ""
        guard HookInstaller.isInstalled(settingsText: current, bridge: HookInstaller.bridgeURL()) else { return nil }
        let backup = try HookInstaller.write(try HookInstaller.removed(settingsText: current, bridge: HookInstaller.bridgeURL(),
                                                                       modDirectory: ClaudeLimitsMod.directory()))
        refreshInstallState()
        return backup
    }
}
