import AppKit
import SwiftUI

/// The About window: version, what Context does, privacy, where data lives,
/// and keyboard shortcuts.
struct AboutView: View {
    static let windowID = "about"

    let databasePath: String
    @State private var didCopy = false

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.top, 28)
                .padding(.bottom, 20)

            VStack(alignment: .leading, spacing: 18) {
                section("How it works") {
                    Text("A workspace lists the applications, files, folders, and web pages you use for one project. Activate it to open them all at once. Context reports anything it could not open, so nothing fails silently.")
                }
                section("Privacy") {
                    Text("Your workspaces stay on this Mac. Context needs no account, sends no data anywhere, and never records your screen, keystrokes, or document contents. It can open only the items you add.")
                }
                section("Your data") {
                    HStack(alignment: .firstTextBaseline) {
                        Text(abbreviated(databasePath))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer(minLength: 8)
                        Button("Show in Finder") { showDataInFinder() }
                            .controlSize(.small)
                    }
                }
                section("Keyboard shortcuts") {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                        ForEach(Self.shortcuts, id: \.keys) { shortcut in
                            GridRow {
                                Text(shortcut.keys)
                                    .font(.body.monospaced())
                                    .foregroundStyle(.secondary)
                                    .gridColumnAlignment(.trailing)
                                Text(shortcut.action)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 28)

            Divider().padding(.top, 20)

            HStack {
                Text(systemSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(didCopy ? "Copied" : "Copy Version Info") { copyVersionInfo() }
                    .controlSize(.small)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
        }
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var header: some View {
        VStack(spacing: 6) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text("Context")
                .font(.title.weight(.semibold))
            Text(versionText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Text("Return to a project with the tools and materials you need, without rebuilding your working environment by hand.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 360)
                .padding(.top, 4)
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
            content()
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Information

    private static let shortcuts: [(keys: String, action: String)] = [
        ("⌘K", "Command palette"),
        ("⌘N", "New workspace"),
        ("⇧⌘I", "Import a workspace"),
        ("⌘↩", "Activate the selected workspace"),
        ("⌘E", "Edit workspace"),
        ("⌘D", "Duplicate workspace"),
        ("⌘S", "Snapshots"),
        ("⌘Y", "Activation history"),
        ("⌥⌘W", "Close workspace"),
        ("⇧⌘O", "Add files"),
        ("⇧⌘L", "Add a web page"),
        ("⌫", "Remove selected resources"),
        ("⌘⌫", "Delete workspace"),
        ("⌘,", "Settings"),
    ]

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        guard let version = info?["CFBundleShortVersionString"] as? String else {
            return "Development build"
        }
        let build = info?["CFBundleVersion"] as? String
        return build.map { "Version \(version) (\($0))" } ?? "Version \(version)"
    }

    private var systemSummary: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let architecture = "Apple silicon"
        #else
        let architecture = "Intel"
        #endif
        return "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion) · \(architecture)"
    }

    private func abbreviated(_ path: String) -> String {
        // Inside the sandbox, NSHomeDirectory is the container, so use the real home.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let realHome = home.components(separatedBy: "/Library/Containers/").first ?? home
        return path.hasPrefix(realHome) ? "~" + path.dropFirst(realHome.count) : path
    }

    private func showDataInFinder() {
        let url = URL(fileURLWithPath: databasePath)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    private func copyVersionInfo() {
        let text = "Context \(versionText.replacingOccurrences(of: "Version ", with: ""))\n\(systemSummary)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        didCopy = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            didCopy = false
        }
    }
}
