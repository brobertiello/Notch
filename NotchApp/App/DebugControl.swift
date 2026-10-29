#if DEBUG
import AppKit
import os

/// Debug-only remote control so the panel can be driven from a shell during development
/// (`scripts/notch-debug.swift <command>`), e.g. to screenshot states without clicking.
///
/// Commands: open, close, toggle, peek, tab:<moduleID>, enable:<moduleID>, disable:<moduleID>,
/// simulate:<0-3> (LiveActivity.Kind raw value), clear,
/// media:<toggle|next|previous|spotify|music|upnext|play-upnext-1…3>,
/// shelf:add:<path>, shelf:clear, dragtarget:<keep|airdrop|end>,
/// pomodoro:<toggle|reset|short|long|focus>, todo:add:<text>,
/// notch:<highlight|nohighlight|reset|width:N|height:N|offset:N|radius:N|brightness:N>.
@MainActor
final class DebugControl {
    static let notificationName = Notification.Name("com.brobertiello.notch.debug")

    private var observer: NSObjectProtocol?
    private let debugActivities: DebugActivities

    init(screenManager: ScreenManager, registry: ModuleRegistry, activityCenter: ActivityCenter) {
        debugActivities = DebugActivities(center: activityCenter)
        observer = DistributedNotificationCenter.default().addObserver(forName: Self.notificationName, object: nil, queue: .main) { [weak self, weak screenManager, weak registry] note in
            let command = note.object as? String ?? ""
            MainActor.assumeIsolated {
                guard let self, let screenManager, let registry else { return }
                self.run(command, screenManager: screenManager, registry: registry)
            }
        }
    }

    private func runMedia(_ action: String, registry: ModuleRegistry) {
        guard let media = (registry.module(.media) as? MediaModule)?.controller else { return }
        switch action {
        case "toggle": media.togglePlayPause()
        case "next": media.next()
        case "previous": media.previous()
        case "spotify": media.select(.spotify)
        case "music": media.select(.appleMusic)
        case "upnext": media.refreshUpNext()
        case let other where other.hasPrefix("play-upnext-"):
            if let index = Int(other.dropFirst("play-upnext-".count)), media.upNext.indices.contains(index - 1) {
                media.play(media.upNext[index - 1])
            }
        default: break
        }
        Logger.app.debug("media \(action): \(media.nowPlaying?.title ?? "nothing") playing=\(media.isPlaying) backend=\(media.backend.rawValue) upNext=\(media.upNext.map(\.title))")
    }

    private func run(_ command: String, screenManager: ScreenManager, registry: ModuleRegistry) {
        let parts = command.split(separator: ":", maxSplits: 1).map(String.init)
        let argument = parts.count > 1 ? parts[1] : ""
        switch parts.first {
        case "open": screenManager.activeController?.open()
        case "close": screenManager.closeAll()
        case "toggle": screenManager.toggle()
        case "peek": screenManager.activeController?.peek()
        case "tab": ModuleID(rawValue: argument).map { screenManager.activeController?.open(tab: $0) }
        case "enable": ModuleID(rawValue: argument).map { registry.setEnabled($0, true) }
        case "disable": ModuleID(rawValue: argument).map { registry.setEnabled($0, false) }
        case "simulate": Int(argument).flatMap(LiveActivity.Kind.init(rawValue:)).map(debugActivities.simulate)
        case "clear": debugActivities.clear()
        case "media": runMedia(argument, registry: registry)
        case "shelf":
            let store = (registry.module(.shelf) as? ShelfModule)?.store
            if argument.hasPrefix("add:") { store?.add([URL(fileURLWithPath: String(argument.dropFirst(4)))]) }
            if argument == "clear" { store?.clear() }
        case "pomodoro", "todo":
            guard let tools = registry.module(.tools) as? ToolsModule else { break }
            switch argument {
            case "toggle": tools.timer.toggle()
            case "reset": tools.timer.reset()
            case "short": tools.timer.select(.shortBreak)
            case "long": tools.timer.select(.longBreak)
            case "focus": tools.timer.select(.focus)
            case "plus": tools.timer.adjust(by: 60)
            case "minus": tools.timer.adjust(by: -60)
            case "add": tools.timer.addTimer()
            case "next": tools.timer.timers.others.first.map { tools.timer.selectTimer($0.id) }
            case "remove": tools.timer.timers.others.last.map { tools.timer.removeTimer($0.id) }
            case let text where text.hasPrefix("set:"): Int(text.dropFirst(4)).map { tools.timer.setDuration(minutes: $0) }
            case let text where text.hasPrefix("add:"): tools.todos.add(String(text.dropFirst(4)))
            default: break
            }
        case "focus":
            // Probe focus-on-demand: become key like a text-field click, then hand focus back.
            guard let panel = screenManager.activeController?.panel else { break }
            panel.beginTextInput()
            Logger.app.notice("focus probe: began — panel key=\(panel.isKeyWindow), NSApp.keyWindow is panel=\(NSApp.keyWindow === panel)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                panel.endTextInput()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    Logger.app.notice("focus probe: ended — panel key=\(panel.isKeyWindow), NSApp.keyWindow=\(NSApp.keyWindow.map { String(describing: type(of: $0)) } ?? "nil"), front app=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")")
                }
            }
        case "agents":
            guard let agents = registry.module(.agents) as? AgentsModule else { break }
            if argument == "install" || argument == "remove" {
                do {
                    let backup = argument == "install" ? try agents.installHooks(includeStatusLine: true) : try agents.removeHooks()
                    Logger.app.notice("agents \(argument, privacy: .public): ok, backup=\(backup?.path ?? "none", privacy: .public)")
                } catch {
                    Logger.app.error("agents \(argument, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                }
                break
            }
            let store = agents.store
            guard let first = store.pending.first else { break }
            switch argument {
            case "allow": store.decide(first, .allowOnce)
            case "always": store.decide(first, .alwaysAllow)
            case "deny": store.decide(first, .deny)
            default: break
            }
        case "settingswindow": NotchCommands.openSettingsWindow(module: ModuleID(rawValue: argument))
        case "web":
            guard let browser = (registry.module(.web) as? WebModule)?.browser else { break }
            if argument.hasPrefix("go:") { browser.go(String(argument.dropFirst(3))) }
            if argument.hasPrefix("fullscreen") {
                // web:fullscreen[:selector] — the element a player's fullscreen button would use.
                let selector = argument.dropFirst("fullscreen".count).drop(while: { $0 == ":" })
                let target = selector.isEmpty ? "video" : String(selector)
                browser.webView?.evaluateJavaScript("document.querySelector(\(String(reflecting: target)))?.requestFullscreen()")
            }
            if argument == "exitfullscreen" { browser.exitPageFullscreen() }
            // Tabs: web:newtab[:url], web:private[:url], web:select:<index>, web:closetab.
            if argument.hasPrefix("newtab") || argument.hasPrefix("private") {
                let isPrivate = argument.hasPrefix("private")
                let text = argument.drop(while: { $0 != ":" }).dropFirst()
                browser.newTab(url: WebAddress.resolve(String(text), engine: browser.searchEngine), isPrivate: isPrivate)
            }
            if argument.hasPrefix("select:"), let index = Int(argument.dropFirst(7)), browser.tabs.indices.contains(index) {
                browser.select(browser.tabs[index].id)
            }
            if argument == "closetab", let id = browser.selectedTabID { browser.closeTab(id) }
            // Notices: web:follow, web:allow, web:dismiss. Filters: web:updatefilters.
            if argument == "follow" { browser.followNotice() }
            if argument == "allow" { browser.allowNoticeSite() }
            if argument == "dismiss" { browser.dismissNotice() }
            if argument == "updatefilters" { browser.contentBlocker.updateNow() }
            if argument.hasPrefix("tabbar:") { browser.showsTabBar = argument == "tabbar:on" }
            // Current site's settings: web:site:js|block|redirects|lockdown:on|off, web:site:reset.
            if argument.hasPrefix("site:"), let site = browser.currentSite {
                let parts = argument.split(separator: ":").dropFirst().map(String.init)
                let on = parts.last == "on"
                switch parts.first {
                case "js": browser.updateSettings(for: site) { $0.allowsJavaScript = on }
                case "block": browser.updateSettings(for: site) { $0.blocksContent = on }
                case "redirects": browser.updateSettings(for: site) { $0.allowsRedirects = on }
                case "lockdown": browser.updateSettings(for: site) { $0.lockdown = on }
                case "reset": browser.resetSettings(for: site)
                default: break
                }
            }
            if argument.hasPrefix("eval:") {
                // web:eval:<js> — the result (JSON) lands in ~/Library/Caches/notch-debug-eval.txt.
                let out = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Caches/notch-debug-eval.txt")
                browser.webView?.evaluateJavaScript("JSON.stringify((() => (\(argument.dropFirst(5))))())") { result, error in
                    let text = (result as? String) ?? "error: \(error.map { String(describing: $0) } ?? "nil")"
                    try? text.write(to: out, atomically: true, encoding: .utf8)
                }
            }
            // web:state — the summary below lands in ~/Library/Caches/notch-debug-web.txt (after a beat,
            // so the command's own effect shows).
            if argument == "state" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    let tabs = browser.tabs.map { ($0.id == browser.selectedTabID ? "*" : "") + ($0.isPrivate ? "p:" : "") + $0.urlString }
                    let text = """
                    tabs=\(tabs)
                    notice=\(browser.notice?.message ?? "-") site=\(browser.notice?.site ?? "-")
                    filters=\(browser.contentBlocker.compiled.keys.map(\.rawValue).sorted()) counts=\(browser.contentBlocker.ruleCounts.map { "\($0.key.rawValue):\($0.value)" }.sorted())
                    status=\(WebFilterStatus.text(browser.contentBlocker))
                    rules=\(browser.selectedTab?.appliedRules ?? [])
                    sites=\(browser.siteSettings.map { "\($0.key): \($0.value.summary)" }.sorted())
                    fullscreen=\(browser.isPageFullscreen) title=\(browser.title)
                    """
                    try? text.write(to: URL(fileURLWithPath: NSHomeDirectory() + "/Library/Caches/notch-debug-web.txt"),
                                    atomically: true, encoding: .utf8)
                }
            }
            let tabs = browser.tabs.map { ($0.id == browser.selectedTabID ? "*" : "") + ($0.isPrivate ? "p:" : "") + $0.urlString }
            Logger.app.notice("web: tabs=\(tabs, privacy: .public) notice=\(browser.notice?.message ?? "-", privacy: .public) filters=\(browser.contentBlocker.compiled.keys.map(\.rawValue).sorted(), privacy: .public) status=\(WebFilterStatus.text(browser.contentBlocker), privacy: .public) rules=\(browser.selectedTab?.appliedRules ?? [], privacy: .public)")
            Logger.app.notice("web: title=\(browser.title, privacy: .public) parked=\(browser.webView?.window?.contentView?.frame.minX ?? -1 == 0 && browser.webView?.window?.alphaValue == 0, privacy: .public) fullscreen=\(browser.isPageFullscreen, privacy: .public)")
        case "mirror":
            guard let camera = (registry.module(.mirror) as? MirrorModule)?.camera else { break }
            switch argument {
            case "start": camera.start()
            case "stop": camera.stop()
            default: break
            }
            Logger.app.notice("mirror: state=\(String(describing: camera.state), privacy: .public)")
        case "notch":
            let settings = screenManager.settings
            let pair = argument.split(separator: ":").map(String.init)
            let number = pair.count > 1 ? Double(pair[1]).map { CGFloat($0) } : nil
            switch pair.first {
            case "highlight": settings.highlightNotch = true
            case "nohighlight": settings.highlightNotch = false
            case "reset": settings.notchCalibration = .standard
            case "width": number.map { settings.notchCalibration.width = $0 }
            case "height": number.map { settings.notchCalibration.height = $0 }
            case "offset": number.map { settings.notchCalibration.offsetX = $0 }
            case "radius": number.map { settings.notchCalibration.bottomRadius = $0 }
            case "brightness": number.map { settings.notchCalibration.brightness = Double($0) }
            default: break
            }
            settings.notchCalibration = settings.notchCalibration.clamped()
            Logger.app.notice("notch: \(String(describing: settings.notchCalibration), privacy: .public) rect=\(String(describing: screenManager.activeController?.panel.frame), privacy: .public)")
        case "dragtarget":
            let zone: DropZone? = argument == "keep" ? .keepOnShelf : argument == "airdrop" ? .airDrop : nil
            screenManager.activeController?.debugShowDragTarget(zone)
        default: Logger.app.error("Unknown debug command: \(command)")
        }
    }
}
#endif
