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
