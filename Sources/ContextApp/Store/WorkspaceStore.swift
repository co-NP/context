import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers
import ContextDomain
import ContextApplication
import ContextInfrastructure

struct AlertMessage: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

enum EditorRequest: Identifiable {
    case create
    case edit(Workspace)

    var id: String {
        switch self {
        case .create: "create"
        case .edit(let workspace): workspace.id.uuidString
        }
    }
}

enum SidebarSection: CaseIterable {
    case pinned, active, archived
}

enum ResourcePickerKind {
    case application, files, folder
}

struct MessageError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// A validated definition waiting for the user to confirm the import.
struct ImportReview: Identifiable {
    let id = UUID()
    let sourceName: String
    let workspace: Workspace
    let resources: [WorkspaceResource]
    let availability: [UUID: ResourceAvailability]

    var relinkCount: Int {
        resources.filter { availability[$0.id]?.suggestsRelink == true }.count
    }

    var notInstalledCount: Int {
        resources.filter { availability[$0.id] == .applicationNotInstalled }.count
    }
}

/// Presentation state for the main window. All persistence goes through
/// the repository and service; this type holds no domain rules of its own.
@MainActor
@Observable
final class WorkspaceStore {
    private(set) var workspaces: [Workspace] = []
    private(set) var resourceCounts: [UUID: Int] = [:]
    var selectedWorkspaceID: UUID?

    private(set) var resources: [WorkspaceResource] = []
    private(set) var availability: [UUID: ResourceAvailability] = [:]
    private(set) var runningBundleIDs: Set<String> = []
    private(set) var latestActivation: ActivationRecord?
    private(set) var hasLoaded = false

    var searchText = ""
    var alert: AlertMessage?
    var editor: EditorRequest?
    var activationSession: ActivationSession?
    var reportToShow: ActivationRecord?
    var pendingDeletion: Workspace?
    var isAddingURL = false
    var isShowingSnapshots = false
    var isShowingPalette = false
    var importReview: ImportReview?
    private(set) var snapshots: [WorkspaceSnapshot] = []

    let databasePath: String

    @ObservationIgnored private let repository: any WorkspaceRepository & ActivationHistoryRepository & SnapshotRepository
    @ObservationIgnored private let service: WorkspaceService
    @ObservationIgnored private let snapshotService: SnapshotService
    @ObservationIgnored private let engine: ActivationEngine
    @ObservationIgnored private let activator: any ResourceActivator
    @ObservationIgnored private let factory: ResourceFactory

    init(
        repository: any WorkspaceRepository & ActivationHistoryRepository & SnapshotRepository,
        engine: ActivationEngine,
        activator: any ResourceActivator,
        factory: ResourceFactory,
        databasePath: String,
        startupError: String?
    ) {
        self.repository = repository
        self.service = WorkspaceService(repository: repository)
        self.snapshotService = SnapshotService(workspaces: repository, snapshots: repository)
        self.engine = engine
        self.activator = activator
        self.factory = factory
        self.databasePath = databasePath
        if let startupError {
            alert = AlertMessage(title: "Context could not open its database", message: startupError)
        }
    }

    // MARK: Derived state

    var selectedWorkspace: Workspace? {
        workspaces.first { $0.id == selectedWorkspaceID }
    }

    var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func workspaces(in section: SidebarSection) -> [Workspace] {
        let visible = workspaces.filter { $0.matches(search: searchText) }
        switch section {
        case .pinned: return visible.filter { $0.isPinned && !$0.isArchived }
        case .active: return visible.filter { !$0.isPinned && !$0.isArchived }
        case .archived: return visible.filter(\.isArchived)
        }
    }

    /// SR-002: unarchived workspaces, most recently activated first.
    func recentWorkspaces(limit: Int = 5, excludingPinned: Bool = false) -> [Workspace] {
        Array(
            workspaces
                .filter { !$0.isArchived && $0.lastActivatedAt != nil && !(excludingPinned && $0.isPinned) }
                .sorted { ($0.lastActivatedAt ?? .distantPast) > ($1.lastActivatedAt ?? .distantPast) }
                .prefix(limit)
        )
    }

    var pinnedWorkspaces: [Workspace] {
        workspaces.filter { $0.isPinned && !$0.isArchived }
    }

    var activeWorkspaces: [Workspace] {
        workspaces.filter { !$0.isArchived }
    }

    /// Files and folders Context can no longer reach, which relinking can fix.
    var resourcesNeedingRelink: [WorkspaceResource] {
        resources.filter { $0.isRelinkable && availability[$0.id]?.suggestsRelink == true }
    }

    var hasSearchResults: Bool {
        SidebarSection.allCases.contains { !workspaces(in: $0).isEmpty }
    }

    // MARK: Loading

    func load() async {
        await attempt("Could not load workspaces") {
            if CommandLine.arguments.contains(SampleData.launchArgument),
               try await repository.fetchWorkspaces().isEmpty {
                try await SampleData.seed(using: service)
            }
            try await reloadWorkspaces()
            if selectedWorkspaceID == nil {
                selectedWorkspaceID = workspaces.first { !$0.isArchived }?.id
            }
        }
        hasLoaded = true
    }

    func loadSelection() async {
        snapshots = []
        guard let id = selectedWorkspaceID else {
            resources = []
            availability = [:]
            latestActivation = nil
            return
        }
        await attempt("Could not load the workspace") {
            let loaded = try await repository.fetchResources(workspaceID: id)
            let latest = try await repository.latestActivation(workspaceID: id)
            guard selectedWorkspaceID == id else { return }
            resources = loaded
            latestActivation = latest
        }
        await refreshStatus()
    }

    /// RS-010, RS-011: availability per resource, plus which configured
    /// applications are running now (§7.4).
    func refreshStatus() async {
        runningBundleIDs = SystemWorkspace.runningBundleIDs()
        let current = resources
        var result: [UUID: ResourceAvailability] = [:]
        for resource in current {
            result[resource.id] = await activator.availability(of: resource)
        }
        if resources.map(\.id) == current.map(\.id) {
            availability = result
        }
    }

    private func reloadWorkspaces() async throws {
        workspaces = try await repository.fetchWorkspaces()
        resourceCounts = try await repository.resourceCounts()
        if let id = selectedWorkspaceID, !workspaces.contains(where: { $0.id == id }) {
            selectedWorkspaceID = nil
        }
    }

    // MARK: Workspaces

    /// Returns an error message, or nil on success.
    func save(_ draft: WorkspaceDraft, for request: EditorRequest) async -> String? {
        do {
            switch request {
            case .create:
                let created = try await service.createWorkspace(draft.makeWorkspace())
                try await reloadWorkspaces()
                selectedWorkspaceID = created.id
            case .edit(let original):
                var updated = workspaces.first { $0.id == original.id } ?? original
                draft.apply(to: &updated)
                _ = try await service.updateWorkspace(updated)
                try await reloadWorkspaces()
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func setPinned(_ pinned: Bool, for workspace: Workspace) async {
        await mutate(workspace) { $0.isPinned = pinned }
    }

    func setArchived(_ archived: Bool, for workspace: Workspace) async {
        await mutate(workspace) {
            $0.isArchived = archived
            if archived { $0.isPinned = false }
        }
    }

    func duplicate(_ workspace: Workspace) async {
        await attempt("Could not duplicate the workspace") {
            let copy = try await service.duplicateWorkspace(id: workspace.id)
            try await reloadWorkspaces()
            selectedWorkspaceID = copy.id
        }
    }

    func delete(_ workspace: Workspace) async {
        await attempt("Could not delete the workspace") {
            try await service.deleteWorkspace(id: workspace.id)
            if selectedWorkspaceID == workspace.id { selectedWorkspaceID = nil }
            try await reloadWorkspaces()
        }
    }

    func move(in section: SidebarSection, from source: IndexSet, to destination: Int) {
        guard !isSearching else { return }
        var ids = workspaces(in: section).map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        let order = SidebarSection.allCases.flatMap { $0 == section ? ids : workspaces(in: $0).map(\.id) }
        let position = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        workspaces = workspaces
            .map { workspace in
                var copy = workspace
                copy.sortOrder = position[workspace.id] ?? workspace.sortOrder
                return copy
            }
            .sorted { $0.sortOrder < $1.sortOrder }
        Task { await attempt("Could not reorder workspaces") { try await service.reorderWorkspaces(order) } }
    }

    private func mutate(_ workspace: Workspace, _ change: (inout Workspace) -> Void) async {
        guard var current = workspaces.first(where: { $0.id == workspace.id }) else { return }
        change(&current)
        let updated = current
        await attempt("Could not update the workspace") {
            _ = try await service.updateWorkspace(updated)
            try await reloadWorkspaces()
        }
    }

    // MARK: Resources

    func chooseResources(_ kind: ResourcePickerKind) {
        guard selectedWorkspace != nil else { return }
        let panel = NSOpenPanel()
        panel.prompt = "Add"
        panel.allowsMultipleSelection = true
        switch kind {
        case .application:
            panel.message = "Choose applications to add to this workspace."
            panel.allowedContentTypes = [.applicationBundle]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
        case .files:
            panel.message = "Choose files to add to this workspace."
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
        case .folder:
            panel.message = "Choose folders to add to this workspace."
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
        }
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task { await addItems(urls) }
    }

    /// Adds files, folders, and applications, plus any web links dropped
    /// from a browser. Items already in the workspace are skipped.
    func addItems(_ urls: [URL]) async {
        guard let workspace = selectedWorkspace, !urls.isEmpty else { return }
        let factory = self.factory
        let workspaceID = workspace.id

        // Bookmark creation touches the file system, so keep it off the main thread.
        let made: [Result<WorkspaceResource, any Error>] = await Task.detached {
            urls.map { url in
                Result {
                    url.isFileURL
                        ? try factory.makeResource(from: url, workspaceID: workspaceID)
                        : try factory.makeURLResource(url.absoluteString, workspaceID: workspaceID)
                }
            }
        }.value

        var known = Set(resources.map(\.target.identityKey))
        var additions: [WorkspaceResource] = []
        var failures: [String] = []
        for (url, result) in zip(urls, made) {
            switch result {
            case .success(let resource):
                if known.insert(resource.target.identityKey).inserted { additions.append(resource) }
            case .failure(let error):
                failures.append("\(url.isFileURL ? url.lastPathComponent : url.absoluteString): \(error.localizedDescription)")
            }
        }
        if !additions.isEmpty {
            await saveResources(resources + additions)
        }
        if !failures.isEmpty {
            alert = AlertMessage(title: "Some items could not be added", message: failures.joined(separator: "\n"))
        }
    }

    /// Returns an error message, or nil on success.
    func addURL(_ input: String, name: String) async -> String? {
        guard let workspace = selectedWorkspace else { return nil }
        do {
            let resource = try factory.makeURLResource(input, displayName: name, workspaceID: workspace.id)
            guard !resources.contains(where: { $0.target.identityKey == resource.target.identityKey }) else {
                return "This address is already in the workspace."
            }
            await saveResources(resources + [resource])
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func removeResources(_ ids: Set<UUID>) async {
        guard !ids.isEmpty else { return }
        await saveResources(resources.filter { !ids.contains($0.id) })
    }

    func moveResources(from source: IndexSet, to destination: Int) {
        var list = resources
        list.move(fromOffsets: source, toOffset: destination)
        resources = list.renumbered()
        Task { await saveResources(list) }
    }

    func setMode(_ mode: ActivationMode, for ids: Set<UUID>) async {
        let now = Date()
        await saveResources(resources.map { resource in
            guard ids.contains(resource.id) else { return resource }
            var copy = resource
            copy.mode = mode
            copy.updatedAt = now
            return copy
        })
    }

    /// Opens one resource on demand, for example a manual one.
    func open(_ resource: WorkspaceResource) async {
        let context = ActivationContext(
            workspaceID: resource.workspaceID,
            policy: Preferences.activationPolicy,
            runningApplicationBundleIDs: runningBundleIDs,
            startedAt: Date()
        )
        do {
            let availability = await activator.availability(of: resource)
            guard availability.isAvailable else { throw ResourceActivationError.unavailable(availability) }
            _ = try await activator.activate(resource, context: context)
        } catch {
            alert = AlertMessage(title: "Could not open “\(resource.displayName)”", message: error.localizedDescription)
        }
        await refreshStatus()
    }

    func revealInFinder(_ resource: WorkspaceResource) {
        switch resource.target {
        case .file(_, let path), .folder(_, let path):
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        case .application(let bundleID, let lastKnownURL):
            if let url = SystemWorkspace.applicationURL(bundleID: bundleID) ?? lastKnownURL {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        case .url, .integration:
            break
        }
    }

    private func saveResources(_ list: [WorkspaceResource]) async {
        guard let id = selectedWorkspaceID else { return }
        await attempt("Could not save the resources") {
            let saved = try await service.replaceResources(list, workspaceID: id)
            guard selectedWorkspaceID == id else { return }
            resources = saved
            resourceCounts[id] = saved.count
        }
        await refreshStatus()
    }

    // MARK: Activation

    /// AC-001: builds the plan and either asks for confirmation or runs it.
    func beginActivation(of workspace: Workspace? = nil) {
        guard activationSession == nil, let target = workspace ?? selectedWorkspace else { return }
        Task {
            await attempt("Could not activate the workspace") {
                let list = try await repository.fetchResources(workspaceID: target.id)
                let plan = ActivationPlan(workspace: target, resources: list, policy: Preferences.activationPolicy)
                let session = ActivationSession(plan: plan)
                activationSession = session
                if plan.needsConfirmation || Preferences.confirmBeforeActivation {
                    session.phase = .confirming
                } else {
                    start(session)
                }
            }
        }
    }

    func start(_ session: ActivationSession) {
        let plan = session.beginRunning()
        let engine = self.engine
        session.task = Task {
            do {
                let record = try await engine.run(plan) { event in
                    await session.apply(event)
                }
                session.finish(with: record)
                await activationDidFinish(record)
            } catch {
                session.fail(error.localizedDescription)
            }
        }
    }

    func dismissActivation() {
        guard let session = activationSession, !session.isRunning else { return }
        activationSession = nil
    }

    private func activationDidFinish(_ record: ActivationRecord) async {
        await attempt("Could not refresh workspaces") { try await reloadWorkspaces() }
        if record.workspaceID == selectedWorkspaceID {
            latestActivation = record
            await refreshStatus()
        }
    }

    // MARK: Command palette

    /// True while a sheet or dialog is up, when the palette should not open.
    var isPresentingModal: Bool {
        editor != nil || activationSession != nil || reportToShow != nil || pendingDeletion != nil
            || isAddingURL || isShowingSnapshots || importReview != nil
    }

    func toggleCommandPalette() {
        if isShowingPalette {
            isShowingPalette = false
        } else if !isPresentingModal {
            isShowingPalette = true
        }
    }

    // MARK: Snapshots

    func showSnapshots() {
        guard selectedWorkspace != nil, activationSession == nil else { return }
        isShowingSnapshots = true
    }

    func loadSnapshots() async {
        guard let id = selectedWorkspaceID else { snapshots = []; return }
        await attempt("Could not load snapshots") {
            let loaded = try await snapshotService.snapshots(workspaceID: id)
            if selectedWorkspaceID == id { snapshots = loaded }
        }
    }

    /// CP-001. Returns an error message, or nil on success.
    func saveSnapshot(named name: String) async -> String? {
        guard let id = selectedWorkspaceID else { return nil }
        do {
            try await snapshotService.capture(workspaceID: id, name: name)
            await loadSnapshots()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// CP-002.
    func updateSnapshot(_ snapshot: WorkspaceSnapshot) async {
        await attempt("Could not update the snapshot") {
            try await snapshotService.update(snapshotID: snapshot.id)
        }
        await loadSnapshots()
    }

    /// Returns an error message, or nil on success.
    func renameSnapshot(_ snapshot: WorkspaceSnapshot, to name: String) async -> String? {
        do {
            try await snapshotService.rename(snapshotID: snapshot.id, to: name)
            await loadSnapshots()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// CP-005. The current resources are saved as a snapshot first.
    func restoreSnapshot(_ snapshot: WorkspaceSnapshot) async {
        await attempt("Could not restore the snapshot") {
            let result = try await snapshotService.restore(snapshotID: snapshot.id)
            if selectedWorkspaceID == snapshot.workspaceID {
                resources = result.resources
                resourceCounts[snapshot.workspaceID] = result.resources.count
            }
        }
        await loadSnapshots()
        await refreshStatus()
    }

    func deleteSnapshot(_ snapshot: WorkspaceSnapshot) async {
        await attempt("Could not delete the snapshot") {
            try await snapshotService.delete(snapshotID: snapshot.id)
        }
        await loadSnapshots()
    }

    // MARK: Import (IM-002, IM-003)

    func importWorkspace() {
        guard activationSession == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.prompt = "Import"
        panel.message = "Choose a workspace definition exported from Context."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await prepareImport(from: url) }
    }

    /// Validates the file and shows what will be imported; nothing is saved yet.
    func prepareImport(from url: URL) async {
        await attempt("Could not import the workspace") {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= WorkspaceExportCodec.maxImportSize else {
                throw MessageError("This file is too large to be a Context workspace definition.")
            }
            let document = try WorkspaceExportCodec.decode(try Data(contentsOf: url))
            let (workspace, resources) = WorkspaceExportCodec.makeWorkspace(from: document)
            var availability: [UUID: ResourceAvailability] = [:]
            for resource in resources {
                availability[resource.id] = await activator.availability(of: resource)
            }
            importReview = ImportReview(
                sourceName: url.lastPathComponent,
                workspace: workspace,
                resources: resources,
                availability: availability
            )
        }
    }

    func confirmImport(_ review: ImportReview) async {
        importReview = nil
        await attempt("Could not import the workspace") {
            let saved = try await service.createWorkspace(review.workspace, resources: review.resources)
            try await reloadWorkspaces()
            selectedWorkspaceID = saved.id
        }
    }

    // MARK: Relinking (§11.2)

    func relink(_ resource: WorkspaceResource) {
        guard let (path, isFolder) = resource.relinkTarget else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = !isFolder
        panel.canChooseDirectories = isFolder
        panel.allowsMultipleSelection = false
        panel.prompt = "Relink"
        panel.message = "Locate “\(resource.displayName)”. It was last at \((path as NSString).abbreviatingWithTildeInPath)."
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: parent.path) { panel.directoryURL = parent }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await applyRelinks([resource.id: url]) }
    }

    /// Finds every missing file and folder inside one chosen folder.
    func relinkFromFolder() {
        let missing = resourcesNeedingRelink
        guard !missing.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Search This Folder"
        panel.message = "Choose a folder that contains the missing items. Context matches each one by the end of its previous path."
        guard panel.runModal() == .OK, let folder = panel.url else { return }

        // Hold access to the folder until the new bookmarks are made.
        let didStart = folder.startAccessingSecurityScopedResource()
        var matches: [UUID: URL] = [:]
        for resource in missing {
            guard let (path, isFolder) = resource.relinkTarget,
                  let match = RelinkMatcher.match(lastKnownPath: path, isFolder: isFolder, in: folder)
            else { continue }
            matches[resource.id] = match
        }
        let unmatched = missing.filter { matches[$0.id] == nil }.map(\.displayName)

        Task {
            let relinked = await applyRelinks(matches)
            if didStart { folder.stopAccessingSecurityScopedResource() }
            var message = "Relinked \(relinked) of \(missing.count) \(missing.count == 1 ? "item" : "items")."
            if !unmatched.isEmpty {
                message += "\n\nNot found in “\(folder.lastPathComponent)”:\n" + unmatched.joined(separator: "\n")
            }
            alert = AlertMessage(title: "Relink from Folder", message: message)
        }
    }

    /// Returns how many resources were relinked.
    @discardableResult
    private func applyRelinks(_ locations: [UUID: URL]) async -> Int {
        guard !locations.isEmpty else { return 0 }
        let factory = self.factory
        let current = resources
        let results: [(UUID, Result<WorkspaceResource, any Error>)] = await Task.detached {
            current.compactMap { resource in
                locations[resource.id].map { url in (resource.id, Result { try factory.relinked(resource, to: url) }) }
            }
        }.value

        var updated = current
        var failures: [String] = []
        for (id, result) in results {
            guard let index = updated.firstIndex(where: { $0.id == id }) else { continue }
            switch result {
            case .success(let resource): updated[index] = resource
            case .failure(let error): failures.append("\(updated[index].displayName): \(error.localizedDescription)")
            }
        }
        await saveResources(updated)
        if !failures.isEmpty {
            alert = AlertMessage(title: "Some items could not be relinked", message: failures.joined(separator: "\n"))
        }
        return results.count - failures.count
    }

    // MARK: Export

    /// IM-001: writes a versioned definition; documents are not copied.
    func export(_ workspace: Workspace) async {
        await attempt("Could not export the workspace") {
            let list = try await repository.fetchResources(workspaceID: workspace.id)
            let data = try WorkspaceExportCodec.encode(workspace, resources: list)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = workspace.name.replacingOccurrences(of: "/", with: "-") + ".json"
            panel.message = "Export a definition of this workspace. Your documents are not copied."
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try data.write(to: url, options: .atomic)
        }
    }

    // MARK: Helpers

    private func attempt(_ title: String, _ operation: () async throws -> Void) async {
        do {
            try await operation()
        } catch {
            alert = AlertMessage(title: title, message: error.localizedDescription)
        }
    }
}

/// Editable fields of a workspace, for the editor sheet.
struct WorkspaceDraft {
    var name = ""
    var description = ""
    var category = ""
    var icon = Workspace.defaultIcon
    var accentColor: String?

    init() {}

    init(_ workspace: Workspace) {
        name = workspace.name
        description = workspace.description
        category = workspace.category ?? ""
        icon = workspace.icon
        accentColor = workspace.accentColor
    }

    func makeWorkspace() -> Workspace {
        Workspace(name: name, description: description, icon: icon, accentColor: accentColor, category: category)
    }

    func apply(to workspace: inout Workspace) {
        workspace.name = name
        workspace.description = description
        workspace.category = category
        workspace.icon = icon
        workspace.accentColor = accentColor
    }
}
