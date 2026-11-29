import SwiftUI
import ContextDomain
import ContextApplication
import ContextInfrastructure

/// Save, update, rename, restore, and delete snapshots of the selected
/// workspace's resource list (§6.3).
struct SnapshotsView: View {
    private enum PendingAction: Identifiable {
        case restore(WorkspaceSnapshot)
        case update(WorkspaceSnapshot)
        case delete(WorkspaceSnapshot)

        var id: String {
            switch self {
            case .restore(let s): "restore-\(s.id)"
            case .update(let s): "update-\(s.id)"
            case .delete(let s): "delete-\(s.id)"
            }
        }

        var snapshot: WorkspaceSnapshot {
            switch self {
            case .restore(let s), .update(let s), .delete(let s): s
            }
        }
    }

    @Environment(WorkspaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var errorMessage: String?
    @State private var pending: PendingAction?
    @State private var renaming: WorkspaceSnapshot?
    @State private var renameText = ""
    @State private var includeWindows = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Snapshots of “\(store.selectedWorkspace?.name ?? "")”")
                    .font(.title3.weight(.semibold))
                Text("A snapshot saves this workspace’s resource list so you can return to it later. It does not save open windows or document contents.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                TextField("Snapshot name", text: $name, prompt: Text(defaultName))
                    .textFieldStyle(.roundedBorder)
                    .focused($nameFocused)
                    .onSubmit(save)
                Button("Save Snapshot", action: save)
                    .disabled(store.resources.isEmpty)
            }
            if AccessibilityWindowService.isTrusted {
                Toggle("Include window positions of running apps", isOn: $includeWindows)
                    .help("Used to restore window positions when activating, if turned on in Settings.")
            }
            if store.resources.isEmpty {
                Text("Add resources to this workspace before saving a snapshot.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }

            if store.snapshots.isEmpty {
                ContentUnavailableView(
                    "No Snapshots",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Saved snapshots appear here, newest first.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(store.snapshots) { snapshot in
                    row(for: snapshot)
                        .contextMenu { menu(for: snapshot) }
                }
                .listStyle(.bordered)
            }

            HStack {
                Text("Context keeps the \(SnapshotService.retentionLimit) most recent snapshots for each workspace.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 540, height: 480)
        .task {
            await store.loadSnapshots()
            nameFocused = true
        }
        .confirmationDialog(
            pendingTitle,
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) { action in
            switch action {
            case .restore(let snapshot):
                Button("Restore") { Task { await store.restoreSnapshot(snapshot) } }
            case .update(let snapshot):
                Button("Update Snapshot") { Task { await store.updateSnapshot(snapshot) } }
            case .delete(let snapshot):
                Button("Delete Snapshot", role: .destructive) { Task { await store.deleteSnapshot(snapshot) } }
            }
        } message: { action in
            Text(pendingMessage(for: action))
        }
        .alert("Rename Snapshot", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") {
                guard let snapshot = renaming else { return }
                Task {
                    if let message = await store.renameSnapshot(snapshot, to: renameText) {
                        errorMessage = message
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func row(for snapshot: WorkspaceSnapshot) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(snapshot.name)
                Text("\(snapshot.createdAt, format: .dateTime.day().month().year().hour().minute()) · \(resourceCount(snapshot.resourceStates.count))\(snapshot.windowLayouts.isEmpty ? "" : " · window positions")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Restore…") { pending = .restore(snapshot) }
                .controlSize(.small)
            Menu {
                menu(for: snapshot)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More actions for \(snapshot.name)")
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func menu(for snapshot: WorkspaceSnapshot) -> some View {
        Button("Restore…") { pending = .restore(snapshot) }
        Button("Update with Current Resources…") { pending = .update(snapshot) }
        Button("Rename…") {
            renameText = snapshot.name
            renaming = snapshot
        }
        Divider()
        Button("Delete…", role: .destructive) { pending = .delete(snapshot) }
    }

    private var defaultName: String {
        Date().formatted(date: .abbreviated, time: .shortened)
    }

    private var pendingTitle: String {
        switch pending {
        case .restore(let s): "Restore “\(s.name)”?"
        case .update(let s): "Update “\(s.name)”?"
        case .delete(let s): "Delete “\(s.name)”?"
        case nil: ""
        }
    }

    private func pendingMessage(for action: PendingAction) -> String {
        let current = resourceCount(store.resources.count)
        switch action {
        case .restore(let snapshot):
            return "The workspace’s \(current) will be replaced with the \(resourceCount(snapshot.resourceStates.count)) in this snapshot. Your current resources are saved as a snapshot first, so you can undo this."
        case .update:
            return "This snapshot’s contents will be replaced with the workspace’s current \(current)."
        case .delete:
            return "This cannot be undone. The workspace’s resources are not affected."
        }
    }

    private func resourceCount(_ n: Int) -> String {
        "\(n) \(n == 1 ? "resource" : "resources")"
    }

    private func save() {
        guard !store.resources.isEmpty else { return }
        let chosen = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = chosen.isEmpty ? defaultName : chosen
        Task {
            if let message = await store.saveSnapshot(named: finalName, includeWindows: includeWindows) {
                errorMessage = message
            } else {
                errorMessage = nil
                name = ""
            }
        }
    }
}
