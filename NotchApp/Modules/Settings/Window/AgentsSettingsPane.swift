import SwiftUI

/// Settings › Agents: Claude Code hooks. A native-styled equivalent of the panel's
/// `AgentHooksSettings` (which uses the dark notch look): always shows the exact lines that will
/// be added to ~/.claude/settings.json before writing, and backs the file up first.
struct AgentsSettingsPane: View {
    let module: AgentsModule

    @State private var preview: [String]?
    @State private var includeStatusLine = true
    @State private var status: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("Claude Code hooks") {
                    Label(module.store.hooksInstalled ? "Installed" : "Not installed",
                          systemImage: module.store.hooksInstalled ? "checkmark.circle.fill" : "circle.dashed")
                        .foregroundStyle(module.store.hooksInstalled ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                }
                if let status {
                    Text(status).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if module.store.hooksInstalled, !module.store.hooksMissing.isEmpty {
                    Text("New in this version: \(module.store.hooksMissing.joined(separator: ", ")) (subagents under their main agent, plan limits for desktop sessions).")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    if module.store.hooksInstalled, !module.store.hooksMissing.isEmpty, preview == nil {
                        Button("Review & Update…", action: showPreview)
                    }
                    if module.store.hooksInstalled {
                        Button("Remove Hooks") { run { try module.removeHooks() } }
                            .accessibilityHint("Removes Notch's entries from ~/.claude/settings.json after a backup")
                    } else if preview == nil {
                        Button("Review & Install…", action: showPreview)
                    }
                }
            } header: {
                Text("Claude Code")
            } footer: {
                Text("Notch adds hook entries to ~/.claude/settings.json so it can show agent activity and permission requests, and names its small plan-limits mod in CLAUDE_CODE_PLUGIN_DIRS so desktop sessions report the 5-hour and weekly limits too. A backup is saved next to settings.json before any change.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if let lines = preview {
                Section {
                    Toggle("Also add the status line (usage gauges)", isOn: $includeStatusLine)
                        .onChange(of: includeStatusLine) { showPreview() }
                    ScrollView {
                        Text(lines.isEmpty ? "Nothing to add." : lines.joined(separator: "\n"))
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(6)
                    }
                    .frame(minHeight: 80, maxHeight: 200)
                    .background(.background, in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel("Lines to be added to settings.json")
                    HStack {
                        Spacer()
                        Button("Cancel") { preview = nil }
                        Button("Install") {
                            run { try module.installHooks(includeStatusLine: includeStatusLine) }
                            preview = nil
                        }
                        .keyboardShortcut(.defaultAction)
                    }
                } header: {
                    Text("Lines to be added to ~/.claude/settings.json")
                }
            }
        }
        .formStyle(.grouped)
    }

    private func showPreview() {
        do {
            let (current, proposed) = try module.installPreview(includeStatusLine: includeStatusLine)
            preview = AgentHooksSettings.addedLines(from: current, to: proposed)
            status = nil
        } catch {
            preview = nil
            status = "settings.json isn't valid JSON — fix it first."
        }
    }

    private func run(_ action: () throws -> URL?) {
        do {
            let backup = try action()
            status = backup.map { "Done. Backup: \($0.lastPathComponent)" } ?? "Done."
        } catch {
            status = "Failed: \(error.localizedDescription)"
        }
    }
}
