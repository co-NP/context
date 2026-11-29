import SwiftUI
import ContextDomain

struct WorkspaceDetailView: View {
    let workspace: Workspace
    @Environment(WorkspaceStore.self) private var store
    @State private var selection: Set<UUID> = []
    @State private var isDropTargeted = false
    @State private var groupPrompt: GroupPrompt?
    @State private var groupName = ""

    /// Naming a new group, optionally moving resources into it, or renaming one.
    private enum GroupPrompt: Identifiable {
        case create(moving: Set<UUID>)
        case rename(ResourceGroup)

        var id: String {
            switch self {
            case .create: "create"
            case .rename(let group): group.id.uuidString
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if !store.resourcesNeedingRelink.isEmpty {
                relinkBanner
                Divider()
            }
            if store.resources.isEmpty && store.groups.isEmpty {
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
        .alert(groupPromptTitle, isPresented: Binding(get: { groupPrompt != nil }, set: { if !$0 { groupPrompt = nil } })) {
            TextField("Group name", text: $groupName)
            Button(groupPromptButton) { submitGroupPrompt() }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Header and banners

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

    // MARK: Resource list with groups (RS-007)

    private var resourceList: some View {
        List(selection: $selection) {
            let ungrouped = store.resources(inGroup: nil)
            if !ungrouped.isEmpty || store.groups.isEmpty {
                Section(store.groups.isEmpty ? "Resources" : "Ungrouped") {
                    rows(ungrouped, group: nil)
                }
            }
            ForEach(store.groups) { group in
                Section {
                    let members = store.resources(inGroup: group.id)
                    if members.isEmpty {
                        Text("Empty group. Use “Move to Group” on a resource to add it here.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .selectionDisabled()
                    }
                    rows(members, group: group.id)
                } header: {
                    groupHeader(group)
                }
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

    private func rows(_ resources: [WorkspaceResource], group: UUID?) -> some View {
        ForEach(resources) { resource in
            ResourceRow(
                resource: resource,
                availability: store.availability[resource.id],
                isRunning: isRunning(resource),
                openWith: resource.preferredApplicationBundleID.flatMap(applicationName),
                onRelink: { store.relink(resource) }
            )
            .tag(resource.id)
        }
        .onMove { store.moveResources(inGroup: group, from: $0, to: $1) }
    }

    private func groupHeader(_ group: ResourceGroup) -> some View {
        HStack {
            Text(group.title)
            Spacer()
            Menu {
                groupMenu(group)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Actions for group \(group.title)")
        }
        .contextMenu { groupMenu(group) }
    }

    @ViewBuilder
    private func groupMenu(_ group: ResourceGroup) -> some View {
        Button("Rename Group…") {
            groupName = group.title
            groupPrompt = .rename(group)
        }
        Button("Move Up") { Task { await store.moveGroup(group, by: -1) } }
            .disabled(store.groups.first?.id == group.id)
        Button("Move Down") { Task { await store.moveGroup(group, by: 1) } }
            .disabled(store.groups.last?.id == group.id)
        Divider()
        Button("Delete Group", role: .destructive) { Task { await store.deleteGroup(group) } }
    }

    // MARK: Resource context menu

    @ViewBuilder
    private func resourceMenu(for ids: Set<UUID>) -> some View {
        let chosen = store.resources.filter { ids.contains($0.id) }
        if chosen.count == 1, let resource = chosen.first {
            Button("Open") { Task { await store.open(resource) } }
            if resource.isRelinkable {
                openWithMenu(for: resource)
            }
            if resource.canRevealInFinder {
                Button("Show in Finder") { store.revealInFinder(resource) }
            }
            if resource.isRelinkable {
                Button("Relink…") { store.relink(resource) }
            }
            Button(resource.note == nil ? "Add Note…" : "Edit Note…") { store.noteEditing = resource }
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
            Menu("Move to Group") {
                Button("No Group") { Task { await store.moveResources(ids, toGroup: nil) } }
                if !store.groups.isEmpty { Divider() }
                ForEach(store.groups) { group in
                    Button(group.title) { Task { await store.moveResources(ids, toGroup: group.id) } }
                }
                Divider()
                Button("New Group…") {
                    groupName = ""
                    groupPrompt = .create(moving: ids)
                }
            }
            Divider()
            Button(chosen.count == 1 ? "Remove from Workspace" : "Remove \(chosen.count) Items", role: .destructive) {
                Task { await store.removeResources(ids) }
            }
        }
    }

    /// RS-013: choose which app opens a file or folder.
    private func openWithMenu(for resource: WorkspaceResource) -> some View {
        Menu("Open With") {
            Button {
                Task { await store.setPreferredApplication(nil, for: [resource.id]) }
            } label: {
                if resource.preferredApplicationBundleID == nil {
                    Label("Default App", systemImage: "checkmark")
                } else {
                    Text("Default App")
                }
            }
            Divider()
            ForEach(store.applicationsThatOpen(resource), id: \.bundleID) { app in
                Button {
                    Task { await store.setPreferredApplication(app.bundleID, for: [resource.id]) }
                } label: {
                    if resource.preferredApplicationBundleID?.lowercased() == app.bundleID.lowercased() {
                        Label(app.name, systemImage: "checkmark")
                    } else {
                        Text(app.name)
                    }
                }
            }
            Divider()
            Button("Other…") { store.chooseOtherApplication(for: resource) }
        }
    }

    // MARK: Empty state, add menu, footer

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
            Divider()
            Button("Group…") {
                groupName = ""
                groupPrompt = .create(moving: [])
            }
        } label: {
            Label("Add Resource", systemImage: "plus.rectangle.on.rectangle")
        }
        .help("Add a resource or group to this workspace")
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
                Button("History") { store.showHistory() }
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

    // MARK: Helpers

    private var groupPromptTitle: String {
        if case .rename = groupPrompt { return "Rename Group" }
        return "New Group"
    }

    private var groupPromptButton: String {
        if case .rename = groupPrompt { return "Rename" }
        return "Create"
    }

    private func submitGroupPrompt() {
        let name = groupName
        switch groupPrompt {
        case .create(let moving):
            Task {
                if let message = await store.addGroup(named: name) {
                    store.alert = AlertMessage(title: "Could not create the group", message: message)
                } else if !moving.isEmpty, let created = store.groups.last {
                    await store.moveResources(moving, toGroup: created.id)
                }
            }
        case .rename(let group):
            Task {
                if let message = await store.renameGroup(group, to: name) {
                    store.alert = AlertMessage(title: "Could not rename the group", message: message)
                }
            }
        case nil:
            break
        }
    }

    private func isRunning(_ resource: WorkspaceResource) -> Bool {
        if case .application(let bundleID, _) = resource.target {
            return store.runningBundleIDs.contains(bundleID)
        }
        return false
    }

    private func applicationName(_ bundleID: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
            ?? bundleID
    }
}

private struct ResourceRow: View {
    let resource: WorkspaceResource
    let availability: ResourceAvailability?
    let isRunning: Bool
    let openWith: String?
    let onRelink: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ResourceIcon(resource: resource)
            VStack(alignment: .leading, spacing: 1) {
                Text(resource.displayName).lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let note = resource.note {
                    Text(note)
                        .font(.caption)
                        .italic()
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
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

    private var subtitle: String {
        var parts = [resource.type.label, resource.detailText]
        if let openWith { parts.append("Opens with \(openWith)") }
        return parts.joined(separator: " · ")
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
