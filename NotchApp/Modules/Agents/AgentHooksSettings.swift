import SwiftUI

/// Settings row for the Claude Code hooks: status, "Review & install…" (shows the exact lines
/// added to ~/.claude/settings.json before writing anything) and "Remove". Both back up first.
struct AgentHooksSettings: View {
    let module: AgentsModule

    @State private var preview: [String]?
    @State private var includeStatusLine = true
    @State private var status: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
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
                } else if preview == nil {
                    Button("Review & install…") { showPreview() }
                        .buttonStyle(PeekButtonStyle(prominent: true))
                }
            }
            if let lines = preview {
                Toggle("Also add the status line (usage gauges)", isOn: $includeStatusLine)
                    .font(Theme.Fonts.caption)
                    .onChange(of: includeStatusLine) { showPreview() }
                ScrollView {
                    Text(lines.joined(separator: "\n"))
                        .font(Theme.Fonts.mono(Theme.FontSize.caption))
                        .foregroundStyle(Theme.Colors.statusDone)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: Theme.Size.homeRowHeight / 2)
                .padding(Theme.Spacing.sm)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.control).fill(Theme.Colors.input))
                .accessibilityLabel("Lines to be added to settings.json")
                HStack {
                    Text("A backup is saved next to settings.json first.")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.Colors.textTertiary)
                    Spacer(minLength: 0)
                    Button("Cancel") { preview = nil }.buttonStyle(PeekButtonStyle())
                    Button("Install") {
                        run { try module.installHooks(includeStatusLine: includeStatusLine) }
                        preview = nil
                    }
                    .buttonStyle(PeekButtonStyle(prominent: true))
                }
            }
        }
        .padding(.vertical, Theme.Size.rowPaddingV)
        .padding(.horizontal, Theme.Spacing.xs)
    }

    private func showPreview() {
        do {
            let (current, proposed) = try module.installPreview(includeStatusLine: includeStatusLine)
            preview = Self.addedLines(from: current, to: proposed)
            status = nil
        } catch {
            status = "settings.json isn't valid JSON — fix it first"
        }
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
