import SwiftUI
import ContextDomain
import ContextApplication

/// One row in the command palette: a workspace or a command.
struct PaletteItem: Identifiable {
    enum Kind {
        case workspace(Workspace)
        case command(symbol: String)
    }

    let id: String
    let kind: Kind
    let title: String
    let subtitle: String?
    let shortcut: String?
    /// Extra words that should find this item.
    let keywords: [String]
    let perform: @MainActor () -> Void
    /// ⌘↩ action, for workspaces: show without activating.
    let alternate: (@MainActor () -> Void)?
}

/// Keyboard-driven search over workspaces and commands (§7.7, SR-003–SR-005).
struct CommandPaletteView: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(ShortcutManager.self) private var shortcuts
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @State private var query = ""
    @State private var selectedIndex = 0
    @FocusState private var isSearchFocused: Bool

    private struct Section {
        let title: String
        let items: [PaletteItem]
    }

    var body: some View {
        let sections = makeSections()
        let items = sections.flatMap(\.items)

        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Search workspaces and commands", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($isSearchFocused)
                    .onSubmit { run(items, alternate: false) }
                    .accessibilityLabel("Search workspaces and commands")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            Divider()

            if items.isEmpty {
                Text("No matching workspaces or commands")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(sections, id: \.title) { section in
                                Text(section.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 12)
                                    .padding(.top, 10)
                                    .padding(.bottom, 4)
                                    .accessibilityAddTraits(.isHeader)
                                ForEach(section.items) { item in
                                    let index = items.firstIndex { $0.id == item.id } ?? 0
                                    PaletteRow(item: item, isSelected: index == selectedIndex)
                                        .id(item.id)
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            selectedIndex = index
                                            run(items, alternate: false)
                                        }
                                }
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 360)
                    .onChange(of: selectedIndex) {
                        if items.indices.contains(selectedIndex) {
                            proxy.scrollTo(items[selectedIndex].id)
                        }
                    }
                }
            }

            Divider()

            HStack(spacing: 16) {
                hint("↑↓", "Move")
                hint("↩", selectedIsWorkspace(items) ? "Activate" : "Run")
                if selectedIsWorkspace(items) { hint("⌘↩", "Show") }
                Spacer()
                hint("esc", "Close")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .frame(width: 580)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12))
        )
        .shadow(color: .black.opacity(0.25), radius: 30, y: 12)
        .onAppear { isSearchFocused = true }
        .onChange(of: query) { selectedIndex = 0 }
        .onKeyPress(.downArrow) {
            if !items.isEmpty { selectedIndex = min(selectedIndex + 1, items.count - 1) }
            return .handled
        }
        .onKeyPress(.upArrow) {
            selectedIndex = max(selectedIndex - 1, 0)
            return .handled
        }
        .onKeyPress(.escape) {
            store.isShowingPalette = false
            return .handled
        }
        .onKeyPress(keys: [.return]) { press in
            guard press.modifiers.contains(.command) else { return .ignored }
            run(items, alternate: true)
            return .handled
        }
    }

    // MARK: Running items

    private func selectedIsWorkspace(_ items: [PaletteItem]) -> Bool {
        guard items.indices.contains(selectedIndex) else { return false }
        if case .workspace = items[selectedIndex].kind { return true }
        return false
    }

    private func run(_ items: [PaletteItem], alternate: Bool) {
        guard items.indices.contains(selectedIndex) else { return }
        let item = items[selectedIndex]
        let action = alternate ? (item.alternate ?? item.perform) : item.perform
        store.isShowingPalette = false
        // Run after the palette closes, so panels and sheets open cleanly.
        Task { @MainActor in
            await Task.yield()
            action()
        }
    }

    private func hint(_ keys: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(keys)
                .font(.caption.monospaced())
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
            Text(label).font(.caption)
        }
        .foregroundStyle(.secondary)
    }

    // MARK: Building results

    private func makeSections() -> [Section] {
        let workspaces = store.workspaces.map(workspaceItem)
        let commands = commandItems()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmed.isEmpty else {
            // SR-002 "recent": most recently activated first.
            let recent = store.recentWorkspaces().map(workspaceItem)
            let others = recent.isEmpty ? Array(store.activeWorkspaces.prefix(5)).map(workspaceItem) : []
            return [
                Section(title: recent.isEmpty ? "Workspaces" : "Recent Workspaces", items: recent.isEmpty ? others : recent),
                Section(title: "Commands", items: commands),
            ].filter { !$0.items.isEmpty }
        }

        func ranked(_ items: [PaletteItem], penalty: (PaletteItem) -> Int) -> [PaletteItem] {
            items
                .compactMap { item in
                    FuzzyMatch.score(trimmed, fields: [item.title, item.subtitle ?? ""] + item.keywords)
                        .map { (item, $0 - penalty(item)) }
                }
                .sorted { $0.1 > $1.1 }
                .map(\.0)
        }
        let matchingWorkspaces = ranked(workspaces) { item in
            if case .workspace(let workspace) = item.kind, workspace.isArchived { return 200 }
            return 0
        }
        return [
            Section(title: "Workspaces", items: Array(matchingWorkspaces.prefix(8))),
            Section(title: "Commands", items: ranked(commands) { _ in 0 }),
        ].filter { !$0.items.isEmpty }
    }

    private func workspaceItem(_ workspace: Workspace) -> PaletteItem {
        var details: [String] = []
        if workspace.isArchived { details.append("Archived") }
        if let category = workspace.category { details.append(category) }
        let count = store.resourceCounts[workspace.id] ?? 0
        details.append("\(count) \(count == 1 ? "resource" : "resources")")
        if let last = workspace.lastActivatedAt {
            details.append("activated \(last.formatted(.relative(presentation: .named)))")
        }
        return PaletteItem(
            id: "workspace-\(workspace.id)",
            kind: .workspace(workspace),
            title: workspace.name,
            subtitle: details.joined(separator: " · "),
            shortcut: shortcuts.workspaceShortcuts[workspace.id]?.displayString,
            keywords: [workspace.description, "activate", "open", "switch"],
            perform: { [store] in
                store.selectedWorkspaceID = workspace.id
                store.beginActivation(of: workspace)
            },
            alternate: { [store] in store.selectedWorkspaceID = workspace.id }
        )
    }

    private func commandItems() -> [PaletteItem] {
        let store = self.store
        let selected = store.selectedWorkspace
        var items: [PaletteItem] = []

        func command(
            _ id: String, _ title: String, symbol: String, shortcut: String? = nil,
            subtitle: String? = nil, keywords: [String] = [], perform: @escaping @MainActor () -> Void
        ) {
            items.append(PaletteItem(
                id: "command-\(id)", kind: .command(symbol: symbol), title: title, subtitle: subtitle,
                shortcut: shortcut, keywords: keywords, perform: perform, alternate: nil
            ))
        }

        command("new", "New Workspace", symbol: "plus.square", shortcut: "⌘N", keywords: ["create", "add"]) {
            store.editor = .create
        }
        command("import", "Import Workspace…", symbol: "square.and.arrow.down", shortcut: "⇧⌘I", keywords: ["open", "json"]) {
            store.importWorkspace()
        }
        for template in store.templates {
            command("template-\(template.id)", "New from Template “\(template.name)”", symbol: "square.on.square.dashed", keywords: ["create", "template"]) {
                Task { await store.createWorkspace(from: template) }
            }
        }

        if let workspace = selected {
            let context = "In “\(workspace.name)”"
            command("activate", "Activate “\(workspace.name)”", symbol: "play.fill", shortcut: "⌘↩", keywords: ["open", "launch", "start"]) {
                store.beginActivation(of: workspace)
            }
            command("close", "Close “\(workspace.name)”…", symbol: "xmark.square", shortcut: "⌥⌘W", keywords: ["hide", "quit", "deactivate"]) {
                store.pendingClose = workspace
            }
            command("history", "Activation History", symbol: "clock", shortcut: "⌘Y", subtitle: context, keywords: ["reports", "log", "past"]) {
                store.showHistory()
            }
            command("add-app", "Add Application…", symbol: "plus.app", subtitle: context, keywords: ["resource", "launch"]) {
                store.chooseResources(.application)
            }
            command("add-files", "Add Files…", symbol: "doc.badge.plus", shortcut: "⇧⌘O", subtitle: context, keywords: ["resource", "document"]) {
                store.chooseResources(.files)
            }
            command("add-folder", "Add Folder…", symbol: "folder.badge.plus", subtitle: context, keywords: ["resource", "directory"]) {
                store.chooseResources(.folder)
            }
            command("add-url", "Add Web Page…", symbol: "globe", shortcut: "⇧⌘L", subtitle: context, keywords: ["resource", "url", "link", "website", "browser"]) {
                store.isAddingURL = true
            }
            command("snapshots", "Save Snapshot…", symbol: "clock.arrow.circlepath", shortcut: "⌘S", subtitle: context, keywords: ["snapshots", "restore", "history", "capture"]) {
                store.showSnapshots()
            }
            if !store.resourcesNeedingRelink.isEmpty {
                command("relink", "Relink from Folder…", symbol: "link", subtitle: context, keywords: ["missing", "moved", "locate"]) {
                    store.relinkFromFolder()
                }
            }
            command("edit", "Edit Workspace…", symbol: "pencil", shortcut: "⌘E", subtitle: context, keywords: ["rename", "icon", "color"]) {
                store.editor = .edit(workspace)
            }
            if !workspace.isArchived {
                command("pin", workspace.isPinned ? "Unpin Workspace" : "Pin Workspace", symbol: workspace.isPinned ? "pin.slash" : "pin", subtitle: context, keywords: ["favorite"]) {
                    Task { await store.setPinned(!workspace.isPinned, for: workspace) }
                }
            }
            command("duplicate", "Duplicate Workspace", symbol: "plus.square.on.square", shortcut: "⌘D", subtitle: context, keywords: ["copy"]) {
                Task { await store.duplicate(workspace) }
            }
            command("template-save", "Save as Template…", symbol: "square.on.square.dashed", subtitle: context, keywords: ["template", "reuse"]) {
                store.pendingTemplateSource = workspace
            }
            command("share", "Share Workspace…", symbol: "square.and.arrow.up.on.square", subtitle: context, keywords: ["send", "airdrop", "mail"]) {
                Task { await store.share(workspace) }
            }
            command("link", "Copy Activation Link", symbol: "link.badge.plus", subtitle: context, keywords: ["url", "shortcuts", "automation"]) {
                store.copyActivationLink(for: workspace)
            }
            let isDefault = store.defaultWorkspaceID == workspace.id
            command("default", isDefault ? "Clear Default Workspace" : "Set as Default Workspace", symbol: isDefault ? "star.slash" : "star", subtitle: context, keywords: ["startup", "launch"]) {
                store.defaultWorkspaceID = isDefault ? nil : workspace.id
            }
            command("export", "Export Workspace…", symbol: "square.and.arrow.up", subtitle: context, keywords: ["save", "json", "backup", "share"]) {
                Task { await store.export(workspace) }
            }
            command("archive", workspace.isArchived ? "Unarchive Workspace" : "Archive Workspace", symbol: "archivebox", subtitle: context, keywords: ["hide"]) {
                Task { await store.setArchived(!workspace.isArchived, for: workspace) }
            }
            if let latest = store.latestActivation, latest.workspaceID == workspace.id {
                command("report", "Show Last Activation Report", symbol: "list.bullet.clipboard", subtitle: context, keywords: ["history", "results"]) {
                    store.reportToShow = latest
                }
            }
        }

        let openSettings = self.openSettings
        command("settings", "Settings…", symbol: "gearshape", shortcut: "⌘,", keywords: ["preferences", "options"]) {
            openSettings()
        }
        command("diagnostics", "Export Diagnostics…", symbol: "stethoscope", keywords: ["bug", "report", "problem", "support"]) {
            Task { await store.exportDiagnostics() }
        }
        let openWindow = self.openWindow
        command("about", "About Context", symbol: "info.circle", keywords: ["version", "help", "privacy"]) {
            openWindow(id: AboutView.windowID)
        }
        return items
    }
}

private struct PaletteRow: View {
    let item: PaletteItem
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .lineLimit(1)
                if let subtitle = item.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(isSelected ? Color.white.opacity(0.85) : .secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let shortcut = item.shortcut {
                Text(shortcut)
                    .font(.caption.monospaced())
                    .foregroundStyle(isSelected ? Color.white.opacity(0.85) : .secondary)
            }
        }
        .foregroundStyle(isSelected ? Color.white : .primary)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.accentColor : .clear)
        )
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private var icon: some View {
        switch item.kind {
        case .workspace(let workspace):
            WorkspaceBadge(workspace: workspace, size: 24)
        case .command(let symbol):
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundStyle(isSelected ? Color.white : .secondary)
                .accessibilityHidden(true)
        }
    }
}
