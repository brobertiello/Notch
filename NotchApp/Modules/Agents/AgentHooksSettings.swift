import SwiftUI

/// Settings row for the Claude Code hooks: status and "Remove" (backs up first). Installing goes
/// through Settings › Agents, which shows the exact lines added to ~/.claude/settings.json before
/// writing anything — the panel page has no room for that preview.
struct AgentHooksSettings: View {
    let module: AgentsModule

    @State private var status: String?

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Claude Code hooks").font(Theme.Fonts.body)
                Text(status ?? (module.store.hooksInstalled ? "Installed in ~/.claude/settings.json" : "Not installed"))
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if module.store.hooksInstalled {
                Button("Remove") { run { try module.removeHooks() } }
                    .buttonStyle(PeekButtonStyle())
                    .accessibilityHint("Removes Notch's entries from ~/.claude/settings.json after a backup")
            } else {
                Button("Review & install…") { NotchCommands.openSettingsWindow(module: .agents) }
                    .buttonStyle(PeekButtonStyle(prominent: true))
                    .accessibilityHint("Opens Settings › Agents to review the changes first")
            }
        }
        .padding(.vertical, Theme.Size.rowPaddingV)
        .padding(.horizontal, Theme.Spacing.xs)
    }

    private func run(_ action: () throws -> URL?) {
        do {
            let backup = try action()
            status = backup.map { "Done · backup: \($0.lastPathComponent)" }
        } catch {
            status = "Failed: \(error.localizedDescription)"
        }
    }

    /// Lines of `proposed` that aren't in `current` (installing only adds), prefixed "+ ".
    static func addedLines(from current: String, to proposed: String) -> [String] {
        var remaining = current.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        return proposed.components(separatedBy: "\n").compactMap { line in
            let key = line.trimmingCharacters(in: .whitespaces)
            if let index = remaining.firstIndex(of: key) {
                remaining.remove(at: index)
                return nil
            }
            return key.isEmpty ? nil : "+ " + line
        }
    }
}
