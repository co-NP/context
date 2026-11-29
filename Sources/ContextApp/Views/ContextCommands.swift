import SwiftUI
import ContextInfrastructure

/// Menu bar commands and keyboard shortcuts for core actions.
struct ContextCommands: Commands {
    let store: WorkspaceStore
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Context") { openWindow(id: AboutView.windowID) }
        }

        CommandGroup(replacing: .newItem) {
            Button("New Workspace") { store.editor = .create }
                .keyboardShortcut("n")
            Menu("New from Template") {
                if store.templates.isEmpty {
                    Text("No Templates")
                }
                ForEach(store.templates) { template in
                    Button(template.name) { Task { await store.createWorkspace(from: template) } }
                }
            }
            Button("Import Workspace…") { store.importWorkspace() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
        }

        CommandMenu("Workspace") {
            let workspace = store.selectedWorkspace
            Button("Command Palette…") { store.toggleCommandPalette() }
                .keyboardShortcut("k")
            Divider()
            Button("Activate") { store.beginActivation() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(workspace == nil || store.activationSession != nil)
            Button("Close Workspace…") { store.pendingClose = workspace }
                .keyboardShortcut("w", modifiers: [.command, .option])
                .disabled(workspace == nil)
            Button("Activation History…") { store.showHistory() }
                .keyboardShortcut("y")
                .disabled(workspace == nil)
            Divider()
            Button("Add Application…") { store.chooseResources(.application) }
                .disabled(workspace == nil)
            Button("Add Files…") { store.chooseResources(.files) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(workspace == nil)
            Button("Add Folder…") { store.chooseResources(.folder) }
                .disabled(workspace == nil)
            Button("Add Web Page…") { store.isAddingURL = true }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(workspace == nil)
            Button("Relink from Folder…") { store.relinkFromFolder() }
                .disabled(store.resourcesNeedingRelink.isEmpty)
            Divider()
            Button("Snapshots…") { store.showSnapshots() }
                .keyboardShortcut("s")
                .disabled(workspace == nil)
            Divider()
            Button("Edit Workspace…") { if let workspace { store.editor = .edit(workspace) } }
                .keyboardShortcut("e")
                .disabled(workspace == nil)
            Button("Duplicate") { if let workspace { Task { await store.duplicate(workspace) } } }
                .keyboardShortcut("d")
                .disabled(workspace == nil)
            Button("Save as Template…") { store.pendingTemplateSource = workspace }
                .disabled(workspace == nil)
            Button(workspace.map { store.defaultWorkspaceID == $0.id } == true ? "Clear Default Workspace" : "Set as Default Workspace") {
                if let workspace {
                    store.defaultWorkspaceID = store.defaultWorkspaceID == workspace.id ? nil : workspace.id
                }
            }
            .disabled(workspace == nil)
            Divider()
            Button("Share…") { if let workspace { Task { await store.share(workspace) } } }
                .disabled(workspace == nil)
            Button("Export…") { if let workspace { Task { await store.export(workspace) } } }
                .disabled(workspace == nil)
            Button("Copy Activation Link") { if let workspace { store.copyActivationLink(for: workspace) } }
                .disabled(workspace == nil)
            Divider()
            Button("Delete Workspace…") { store.pendingDeletion = workspace }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(workspace == nil)
        }

        CommandGroup(after: .help) {
            Button("Export Diagnostics…") { Task { await store.exportDiagnostics() } }
        }
    }
}
