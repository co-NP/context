import SwiftUI
import ContextDomain

struct WorkspaceDetailView: View {
    let workspace: Workspace
    @Environment(WorkspaceStore.self) private var store
    @State private var selection: Set<UUID> = []
    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if !store.resourcesNeedingRelink.isEmpty {
                relinkBanner
                Divider()
            }
            if store.resources.isEmpty {
                emptyResources
            } else {
                resourceList
            }
            Divider()
            footer
        }
        .navigationTitle(workspace.name)
        .navigationSubtitle(workspace.category ?? "")
        .dropDestination(for: URL.self) { urls, _ in
            Task { await store.addItems(urls) }
            return !urls.isEmpty
        } isTargeted: { isDropTargeted = $0 }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .toolbar {
            ToolbarItemGroup {
                addMenu
                Button {
                    store.showSnapshots()
                } label: {
                    Label("Snapshots", systemImage: "clock.arrow.circlepath")
                }
                .help("Snapshots (⌘S)")
                Button {
                    store.editor = .edit(workspace)
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
                .help("Edit Workspace (⌘E)")
                Button {
                    store.beginActivation(of: workspace)
                } label: {
                    Label("Activate", systemImage: "play.fill")
                }
                .help("Activate Workspace (⌘↩)")
                .disabled(store.activationSession != nil)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            WorkspaceBadge(workspace: workspace, size: 52)
            VStack(alignment: .leading, spacing: 4) {
                if let category = workspace.category {
                    Text(category.uppercased())
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Text(workspace.name)
                    .font(.title2.weight(.semibold))
                    .textSelection(.enabled)
                if !workspace.description.isEmpty {
                    Text(workspace.description)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            Spacer()
        }
        .padding(20)
    }

    private var resourceList: some View {
        List(selection: $selection) {
            Section("Resources") {
                ForEach(store.resources) { resource in
                    ResourceRow(
                        resource: resource,
                        availability: store.availability[resource.id],
                        isRunning: isRunning(resource),
                        onRelink: { store.relink(resource) }
                    )
                    .tag(resource.id)
                }
                .onMove { store.moveResources(from: $0, to: $1) }
            }
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            resourceMenu(for: ids)
        } primaryAction: { ids in
            if ids.count == 1, let resource = store.resources.first(where: { ids.contains($0.id) }) {
                Task { await store.open(resource) }
            }
        }
        .onDeleteCommand {
            Task { await store.removeResources(selection) }
        }
    }

    @ViewBuilder
    private func resourceMenu(for ids: Set<UUID>) -> some View {
        let chosen = store.resources.filter { ids.contains($0.id) }
        if chosen.count == 1, let resource = chosen.first {
            Button("Open") { Task { await store.open(resource) } }
            if resource.canRevealInFinder {
                Button("Show in Finder") { store.revealInFinder(resource) }
            }
            if resource.isRelinkable {
                Button("Relink…") { store.relink(resource) }
            }
            Divider()
        }
        if !chosen.isEmpty {
            Menu("When Activating") {
                ForEach(ActivationMode.allCases, id: \.self) { mode in
                    Button {
                        Task { await store.setMode(mode, for: ids) }
                    } label: {
                        if chosen.allSatisfy({ $0.mode == mode }) {
                            Label(mode.menuLabel, systemImage: "checkmark")
                        } else {
                            Text(mode.menuLabel)
                        }
                    }
                }
            }
            Divider()
            Button(chosen.count == 1 ? "Remove from Workspace" : "Remove \(chosen.count) Items", role: .destructive) {
                Task { await store.removeResources(ids) }
            }
        }
    }

    private var relinkBanner: some View {
        let count = store.resourcesNeedingRelink.count
        return HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text("\(count) \(count == 1 ? "item" : "items") can’t be found. Relink to open \(count == 1 ? "it" : "them") again.")
            Spacer()
            Button("Relink from Folder…") { store.relinkFromFolder() }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.08))
    }

    private var emptyResources: some View {
        ContentUnavailableView {
            Label("No Resources", systemImage: "tray")
        } description: {
            Text("Add applications, files, folders, or web pages. You can also drag items here from Finder or a browser.")
        } actions: {
            addMenu.fixedSize()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var addMenu: some View {
        Menu {
            Button("Application…") { store.chooseResources(.application) }
            Button("Files…") { store.chooseResources(.files) }
            Button("Folder…") { store.chooseResources(.folder) }
            Button("Web Page…") { store.isAddingURL = true }
        } label: {
            Label("Add Resource", systemImage: "plus.rectangle.on.rectangle")
        }
        .help("Add a resource to this workspace")
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Group {
                if let last = workspace.lastActivatedAt {
                    Text("Last activated \(last, format: .relative(presentation: .named))")
                } else {
                    Text("Not activated yet")
                }
            }
            .foregroundStyle(.secondary)

            if let latest = store.latestActivation, latest.workspaceID == workspace.id {
                Button("View Report") { store.reportToShow = latest }
                    .buttonStyle(.link)
            }
            Spacer()
            Button {
                store.beginActivation(of: workspace)
            } label: {
                Label("Activate Workspace", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(store.activationSession != nil)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func isRunning(_ resource: WorkspaceResource) -> Bool {
        if case .application(let bundleID, _) = resource.target {
            return store.runningBundleIDs.contains(bundleID)
        }
        return false
    }
}

private struct ResourceRow: View {
    let resource: WorkspaceResource
    let availability: ResourceAvailability?
    let isRunning: Bool
    let onRelink: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ResourceIcon(resource: resource)
            VStack(alignment: .leading, spacing: 1) {
                Text(resource.displayName).lineLimit(1)
                Text("\(resource.type.label) · \(resource.detailText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if isRunning {
                Tag(text: "Running", tint: .green)
            }
            if resource.mode != .required {
                Tag(text: resource.mode.label, tint: .secondary)
            }
            if resource.isRelinkable, availability?.suggestsRelink == true {
                Button("Relink…", action: onRelink)
                    .controlSize(.small)
            }
            AvailabilityIndicator(availability: availability)
        }
        .padding(.vertical, 3)
        .opacity(resource.mode == .manual ? 0.75 : 1)
        .accessibilityElement(children: .combine)
    }
}

private struct Tag: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.12), in: Capsule())
    }
}

private struct AvailabilityIndicator: View {
    let availability: ResourceAvailability?

    var body: some View {
        switch availability {
        case nil:
            Color.clear.frame(width: 16, height: 16)
        case .available?:
            Image(systemName: "checkmark.circle")
                .foregroundStyle(.secondary)
                .help("Available")
                .accessibilityLabel("Available")
        case let unavailable?:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .help(unavailable.explanation)
                .accessibilityLabel(unavailable.explanation)
        }
    }
}
