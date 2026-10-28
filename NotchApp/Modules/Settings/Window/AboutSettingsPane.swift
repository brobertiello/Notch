import AppKit
import SwiftUI

/// Settings › About: version and where Notch keeps its files.
struct AboutSettingsPane: View {
    /// `~/Library/Application Support/Notch`
    nonisolated private static let supportFolder = URL.applicationSupportDirectory.appendingPathComponent("Notch", isDirectory: true)

    var body: some View {
        Form {
            Section {
                LabeledContent("Version", value: Self.version)
                Text("Personal build — not distributed.").foregroundStyle(.secondary)
            } header: {
                Text("Notch")
            }

            Section {
                Button("Open Notch Folder in Finder") { Self.reveal(Self.supportFolder, create: true) }
                    .buttonStyle(.link)
                    .help(Self.supportFolder.path)
                ForEach(Self.subfolders, id: \.path) { folder in
                    if FileManager.default.fileExists(atPath: folder.url.path) {
                        Button("Open \(folder.title) in Finder") { Self.reveal(folder.url, create: false) }
                            .buttonStyle(.link)
                            .help(folder.url.path)
                    }
                }
            } header: {
                Text("Files")
            } footer: {
                Text("To-dos, clipboard history, Shelf files and the Claude Code hook bridge live in ~/Library/Application Support/Notch.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private struct Folder {
        let title: String
        let path: String
        var url: URL { AboutSettingsPane.supportFolder.appendingPathComponent(path, isDirectory: true) }
    }

    private static let subfolders = [Folder(title: "Shelf Files", path: "Shelf"), Folder(title: "Agent Hooks Folder", path: "agents")]

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "\(short) (\($0))" } ?? short
    }

    private static func reveal(_ url: URL, create: Bool) {
        if create { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        NSWorkspace.shared.open(url)
    }
}
