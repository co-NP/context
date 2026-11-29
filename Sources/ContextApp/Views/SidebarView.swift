import SwiftUI
import ContextDomain

struct SidebarView: View {
    @Environment(WorkspaceStore.self) private var store

    var body: some View {
        @Bindable var store = store

        List(selection: $store.selectedWorkspaceID) {
            section(.pinned, title: "Pinned")
            section(.active, title: "Workspaces")
            section(.archived, title: "Archived")
        }
        .navigationSplitViewColumnWidth(min: 210, ideal: 240)
        .overlay {
            if store.isSearching && !store.hasSearchResults {
                ContentUnavailableView.search(text: store.searchText)
            }
        }
        .toolbar {
            ToolbarItem {
                Button {
                    store.editor = .create
                } label: {
                    Label("New Workspace", systemImage: "plus")
                }
                .help("New Workspace (⌘N)")
            }
        }
    }

    @ViewBuilder
    private func section(_ section: SidebarSection, title: String) -> some View {
        let items = store.workspaces(in: section)
        if !items.isEmpty || section == .active {
            Section(title) {
                ForEach(items) { workspace in
                    WorkspaceSidebarRow(
                        workspace: workspace,
                        resourceCount: store.resourceCounts[workspace.id] ?? 0,
                        isDefault: store.defaultWorkspaceID == workspace.id
                    )
                        .tag(workspace.id)
                        .contextMenu { menu(for: workspace) }
                }
                .onMove { store.move(in: section, from: $0, to: $1) }
                .moveDisabled(store.isSearching)
            }
        }
    }

    @ViewBuilder
    private func menu(for workspace: Workspace) -> some View {
        Button("Activate") { store.beginActivation(of: workspace) }
        Button("Close Workspace…") { store.pendingClose = workspace }
        Button("Edit…") { store.editor = .edit(workspace) }
        Divider()
        if !workspace.isArchived {
            Button(workspace.isPinned ? "Unpin" : "Pin") {
                Task { await store.setPinned(!workspace.isPinned, for: workspace) }
            }
        }
        Button(store.defaultWorkspaceID == workspace.id ? "Clear Default Workspace" : "Set as Default Workspace") {
            store.defaultWorkspaceID = store.defaultWorkspaceID == workspace.id ? nil : workspace.id
        }
        Button("Duplicate") { Task { await store.duplicate(workspace) } }
        Button("Save as Template…") { store.pendingTemplateSource = workspace }
        Divider()
        Button("Share…") { Task { await store.share(workspace) } }
        Button("Export…") { Task { await store.export(workspace) } }
        Button("Copy Activation Link") { store.copyActivationLink(for: workspace) }
        Divider()
        Button(workspace.isArchived ? "Unarchive" : "Archive") {
            Task { await store.setArchived(!workspace.isArchived, for: workspace) }
        }
        Divider()
        Button("Delete…", role: .destructive) { store.pendingDeletion = workspace }
    }
}

private struct WorkspaceSidebarRow: View {
    let workspace: Workspace
    let resourceCount: Int
    let isDefault: Bool

    var body: some View {
        HStack(spacing: 8) {
            WorkspaceBadge(workspace: workspace, size: 22)
            Text(workspace.name).lineLimit(1)
            if isDefault {
                Image(systemName: "star.fill")
                    .font(.caption2)
                    .foregroundStyle(.yellow)
                    .help("Default workspace")
                    .accessibilityLabel("Default workspace")
            }
            Spacer(minLength: 4)
            if resourceCount > 0 {
                Text("\(resourceCount)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("\(resourceCount) resources")
            }
        }
        .opacity(workspace.isArchived ? 0.6 : 1)
    }
}
