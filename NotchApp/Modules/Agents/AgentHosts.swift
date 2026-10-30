import AppKit
import Darwin

/// Finds the app hosting a Claude Code session (Terminal, iTerm, VS Code, Cursor, the Claude
/// desktop app…) by walking up from the hook's parent process to the first regular app.
@MainActor
enum AgentHosts {
    static func host(forProcess pid: Int32?, termProgram: String?) -> AgentHost? {
        var current = pid
        var hops = 0
        while let p = current, p > 1, hops < 32 {
            if let app = NSRunningApplication(processIdentifier: p), app.activationPolicy == .regular {
                return AgentHost(name: displayName(for: app), bundleID: app.bundleIdentifier, pid: p)
            }
            current = parent(of: p)
            hops += 1
        }
        // Fall back to the terminal's self-reported name.
        return termProgram.map { AgentHost(name: displayName(forTermProgram: $0), bundleID: nil, pid: nil) }
    }

    static func isAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    nonisolated static let claudeDesktopBundleID = "com.anthropic.claudefordesktop"

    /// Brings the session forward: in the Claude desktop app, its own chat (the app's
    /// `claude://code/continue?session=<id>` link opens that session); elsewhere, its app.
    static func jump(to sessionID: String, host: AgentHost?) {
        guard host?.bundleID == claudeDesktopBundleID else { return activate(host) }
        // The app's link takes its own session id (`local_…`), not Claude Code's: look it up in the
        // app's session records, off the main thread. Unknown (a brand-new session): just bring the app up.
        Task {
            let localID = await Task.detached(priority: .userInitiated) { desktopSessionID(forCLISession: sessionID) }.value
            if let localID, let url = desktopURL(sessionID: localID) {
                NSWorkspace.shared.open(url)
            } else {
                activate(host)
            }
        }
    }

    /// The desktop app's own id for the session Claude Code calls `cliSessionID`, from its records
    /// in `~/Library/Application Support/Claude/claude-code-sessions/<account>/<org>/local_*.json` (read-only).
    nonisolated static func desktopSessionID(forCLISession cliSessionID: String,
                                             in root: URL = URL.applicationSupportDirectory.appendingPathComponent("Claude/claude-code-sessions")) -> String? {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return nil }
        for case let url as URL in enumerator where url.lastPathComponent.hasPrefix("local_") && url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url), let id = desktopRecordID(data, matching: cliSessionID) else { continue }
            return id
        }
        return nil
    }

    /// A session record's `sessionId` when its `cliSessionId` matches. Pure — tested.
    nonisolated static func desktopRecordID(_ data: Data, matching cliSessionID: String) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["cliSessionId"] as? String == cliSessionID,
              let id = object["sessionId"] as? String, id.hasPrefix("local_") else { return nil }
        return id
    }

    /// The desktop app's link to one of its sessions (`local_…`). Pure — tested.
    nonisolated static func desktopURL(sessionID: String) -> URL? {
        var components = URLComponents()
        components.scheme = "claude"
        components.host = "code"
        components.path = "/continue"
        components.queryItems = [URLQueryItem(name: "session", value: sessionID)]
        return sessionID.isEmpty ? nil : components.url
    }

    /// "Jump to chat" for a desktop session, "Jump to terminal" otherwise.
    nonisolated static func jumpLabel(_ host: AgentHost?) -> String {
        host?.bundleID == claudeDesktopBundleID ? "Jump to chat" : "Jump to terminal"
    }

    static func activate(_ host: AgentHost?) {
        guard let host else { return }
        if let pid = host.pid, let app = NSRunningApplication(processIdentifier: pid) {
            app.activate()
        } else if let id = host.bundleID, let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
            app.activate()
        }
    }

    nonisolated static func parent(of pid: Int32) -> Int32? {
        processInfo(pid).map(\.kp_eproc.e_ppid).flatMap { $0 > 0 ? $0 : nil }
    }

    /// The long-lived Claude Code process: the first ancestor (starting at `pid`) that isn't a
    /// shell. Hooks run via a short-lived shell, so `$PPID` in the bridge is usually that shell.
    nonisolated static func claudeProcess(from pid: Int32?) -> Int32? {
        let shells: Set<String> = ["sh", "bash", "zsh", "dash", "fish"]
        var current = pid
        var hops = 0
        while let p = current, p > 1, hops < 8 {
            guard let info = processInfo(p) else { return nil }
            if !shells.contains(name(of: info)) { return p }
            current = info.kp_eproc.e_ppid
            hops += 1
        }
        return nil
    }

    nonisolated private static func processInfo(_ pid: Int32) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }

    nonisolated private static func name(of info: kinfo_proc) -> String {
        var comm = info.kp_proc.p_comm
        return withUnsafeBytes(of: &comm) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    private static func displayName(for app: NSRunningApplication) -> String {
        switch app.bundleIdentifier {
        case "com.apple.Terminal": "Terminal"
        case "com.googlecode.iterm2": "iTerm"
        case "com.microsoft.VSCode": "VS Code"
        case "com.todesktop.230313mzl4w4u92": "Cursor"
        case "com.anthropic.claudefordesktop": "Claude"
        default: app.localizedName ?? "App"
        }
    }

    nonisolated static func displayName(forTermProgram term: String) -> String {
        switch term {
        case "Apple_Terminal": "Terminal"
        case "iTerm.app": "iTerm"
        case "vscode": "VS Code"
        case "WarpTerminal": "Warp"
        case "ghostty": "Ghostty"
        default: term
        }
    }
}
