import AppKit
import SwiftUI
import ContextDomain

/// The menu bar item's menu (§7.6).
struct MenuBarContent: View {
    @Environment(WorkspaceStore.self) private var store

    var body: some View {
        if let session = store.activationSession, session.isRunning {
            Text("Activating “\(session.workspace.name)”…")
            Divider()
        }

        let pinned = store.pinnedWorkspaces
        let recent = store.recentWorkspaces(excludingPinned: true)
        if !pinned.isEmpty {
            Section("Pinned") {
                ForEach(pinned) { workspaceButton($0) }
            }
        }
        if !recent.isEmpty {
            Section("Recent") {
                ForEach(recent) { workspaceButton($0) }
            }
        }

        if store.activeWorkspaces.isEmpty {
            Text("No workspaces yet")
        } else {
            Menu("Activate Workspace") {
                ForEach(store.activeWorkspaces) { workspaceButton($0) }
            }
        }

        Divider()
        Button("Open Context") { MainWindow.show() }
        Button("Command Palette…") {
            MainWindow.show()
            if !store.isShowingPalette { store.toggleCommandPalette() }
        }
        SettingsLink { Text("Settings…") }
        Divider()
        Button("Quit Context") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func workspaceButton(_ workspace: Workspace) -> some View {
        Button {
            // Show the window so the progress and report are visible.
            MainWindow.show()
            store.selectedWorkspaceID = workspace.id
            store.beginActivation(of: workspace)
        } label: {
            Label(workspace.name, systemImage: workspace.icon)
        }
        .disabled(store.activationSession != nil)
    }
}
