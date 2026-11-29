import AppKit
import Observation
import ServiceManagement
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
    let groups: [ResourceGroup]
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
    var isShowingHistory = false
    private(set) var groups: [ResourceGroup] = []
    private(set) var history: [ActivationRecord] = []
    private(set) var templates: [WorkspaceTemplate] = []
    var noteEditing: WorkspaceResource?
    var pendingClose: Workspace?
    var pendingTemplateSource: Workspace?
    var defaultWorkspaceID: UUID? = Preferences.defaultWorkspaceID {
        didSet { Preferences.defaultWorkspaceID = defaultWorkspaceID }
    }
    var importReview: ImportReview?
    private(set) var snapshots: [WorkspaceSnapshot] = []

    let databasePath: String
    /// Called after a workspace is deleted, so its shortcut can be removed.
    @ObservationIgnored var onWorkspaceDeleted: ((UUID) -> Void)?

    @ObservationIgnored private let repository: any WorkspaceRepository & ActivationHistoryRepository & SnapshotRepository & TemplateRepository
    @ObservationIgnored private var hasHandledLaunch = false
    @ObservationIgnored private var pendingURLs: [URL] = []
    @ObservationIgnored private var refreshedBookmarkIDs: Set<UUID> = []
    @ObservationIgnored private let service: WorkspaceService
    @ObservationIgnored private let snapshotService: SnapshotService
    @ObservationIgnored private let engine: ActivationEngine
    @ObservationIgnored private let activator: any ResourceActivator
    @ObservationIgnored private let factory: ResourceFactory
    @ObservationIgnored let windows: any WindowLayoutService

    init(
        repository: any WorkspaceRepository & ActivationHistoryRepository & SnapshotRepository & TemplateRepository,
        engine: ActivationEngine,
        activator: any ResourceActivator,
        factory: ResourceFactory,
        windows: any WindowLayoutService,
        databasePath: String,
        startupError: String?
    ) {
        self.repository = repository
        self.service = WorkspaceService(repository: repository)
        self.snapshotService = SnapshotService(workspaces: repository, snapshots: repository, windows: windows)
        self.windows = windows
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
            templates = try await repository.fetchTemplates()
            if defaultWorkspaceID.map({ id in !workspaces.contains { $0.id == id } }) == true {
                defaultWorkspaceID = nil
            }
            if !hasHandledLaunch {
                hasHandledLaunch = true
                handleLaunch()
            } else if selectedWorkspaceID == nil {
                selectedWorkspaceID = recentWorkspaces(limit: 1).first?.id ?? activeWorkspaces.first?.id
            }
        }
        hasLoaded = true
        let queued = pendingURLs
        pendingURLs = []
        queued.forEach(handle(url:))
    }

    /// WS-009 and "recovery after restart" (§3.2): show the last used
    /// workspace, or activate the default one.
    private func handleLaunch() {
        let lastUsed = recentWorkspaces(limit: 1).first ?? activeWorkspaces.first
        switch Preferences.launchBehavior {
        case .showLastUsed:
            selectedWorkspaceID = lastUsed?.id
        case .activateDefault:
            if let id = defaultWorkspaceID, let workspace = workspaces.first(where: { $0.id == id }) {
                selectedWorkspaceID = id
                beginActivation(of: workspace)
            } else {
                selectedWorkspaceID = lastUsed?.id
            }
        }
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
            let loadedGroups = try await repository.fetchGroups(workspaceID: id)
            let latest = try await repository.latestActivation(workspaceID: id)
            guard selectedWorkspaceID == id else { return }
            groups = loadedGroups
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

        // Keep bookmarks fresh after files are moved or renamed (§11.2).
        let factory = self.factory
        let candidates = current.filter { !refreshedBookmarkIDs.contains($0.id) && result[$0.id] == .available }
        let refreshed = await Task.detached { candidates.compactMap { factory.refreshingBookmark(of: $0) } }.value
        guard !refreshed.isEmpty, resources.map(\.id) == current.map(\.id) else { return }
        refreshedBookmarkIDs.formUnion(refreshed.map(\.id))
        let updates = Dictionary(uniqueKeysWithValues: refreshed.map { ($0.id, $0) })
        await saveResources(resources.map { updates[$0.id] ?? $0 })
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
            onWorkspaceDeleted?(workspace.id)
            if defaultWorkspaceID == workspace.id { defaultWorkspaceID = nil }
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
            let saved = try await service.replaceResources(ResourceOrdering.displayOrder(list, groups: groups), workspaceID: id)
            guard selectedWorkspaceID == id else { return }
            resources = saved
            resourceCounts[id] = saved.count
        }
        await refreshStatus()
    }

    // MARK: Activation

    /// AC-001: builds the plan and either asks for confirmation or runs it.
    func beginActivation(of workspace: Workspace? = nil, requireConfirmation: Bool = false) {
        guard activationSession == nil, let target = workspace ?? selectedWorkspace else { return }
        Task {
            await attempt("Could not activate the workspace") {
                let list = try await repository.fetchResources(workspaceID: target.id)
                var plan = ActivationPlan(workspace: target, resources: list, policy: Preferences.activationPolicy)
                plan.windowLayouts = await windowLayouts(for: target.id)
                let session = ActivationSession(plan: plan)
                activationSession = session
                if plan.needsConfirmation || Preferences.confirmBeforeActivation || requireConfirmation {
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

    /// AC-010: positions from the newest snapshot with window data, when
    /// window restoration is turned on and permitted.
    private func windowLayouts(for workspaceID: UUID) async -> [String: WindowMetadata] {
        guard Preferences.restoreWindows, await windows.isAvailable() else { return [:] }
        return (try? await snapshotService.latestWindowLayouts(workspaceID: workspaceID)) ?? [:]
    }

    /// AC-014: retries the given resources and merges the results into
    /// the session's report, which replaces the saved record.
    func retry(_ ids: Set<UUID>, in session: ActivationSession) {
        guard let record = session.record, !ids.isEmpty else { return }
        let workspace = workspaces.first { $0.id == record.workspaceID } ?? session.workspace
        let engine = self.engine
        session.beginRetry(ids)
        session.task = Task {
            do {
                let current = try await repository.fetchResources(workspaceID: record.workspaceID)
                // The user asked for these explicitly, so optional ones open too.
                let targets = current.filter { ids.contains($0.id) }.map { resource -> WorkspaceResource in
                    var copy = resource
                    if copy.mode == .optional { copy.mode = .required }
                    return copy
                }
                var plan = ActivationPlan(workspace: workspace, resources: targets, policy: Preferences.activationPolicy)
                plan.windowLayouts = await windowLayouts(for: workspace.id)
                let retried = try await engine.run(plan, persist: false) { event in
                    await session.apply(event)
                }
                let removed = ids.subtracting(targets.map(\.id)).compactMap { id in
                    record.results.first { $0.resourceID == id }.map {
                        ResourceActivationResult(resourceID: id, displayName: $0.displayName, outcome: .unavailable,
                                                 message: "This item is no longer in the workspace.", startedAt: Date())
                    }
                }
                let merged = record.merging(retried: retried.results + removed)
                try await repository.saveActivation(merged)
                session.finish(with: merged)
                await activationDidFinish(merged)
            } catch {
                session.fail(error.localizedDescription)
            }
        }
    }

    /// Retries the failed items of a past report.
    func retryFromReport(_ record: ActivationRecord) {
        guard activationSession == nil,
              let workspace = workspaces.first(where: { $0.id == record.workspaceID })
        else { return }
        reportToShow = nil
        let session = ActivationSession(record: record, workspace: workspace)
        Task {
            // Let the report sheet close before the activation sheet opens.
            try? await Task.sleep(for: .milliseconds(350))
            activationSession = session
            retry(Set(record.retryableResourceIDs), in: session)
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
            || isAddingURL || isShowingSnapshots || importReview != nil || isShowingHistory
            || noteEditing != nil || pendingClose != nil || pendingTemplateSource != nil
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
    func saveSnapshot(named name: String, includeWindows: Bool = false) async -> String? {
        guard let id = selectedWorkspaceID else { return nil }
        do {
            try await snapshotService.capture(workspaceID: id, name: name, includeWindows: includeWindows)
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
            let (workspace, groups, resources) = WorkspaceExportCodec.makeWorkspace(from: document)
            var availability: [UUID: ResourceAvailability] = [:]
            for resource in resources {
                availability[resource.id] = await activator.availability(of: resource)
            }
            importReview = ImportReview(
                sourceName: url.lastPathComponent,
                workspace: workspace,
                groups: groups,
                resources: resources,
                availability: availability
            )
        }
    }

    func confirmImport(_ review: ImportReview) async {
        importReview = nil
        await attempt("Could not import the workspace") {
            let saved = try await service.createWorkspace(review.workspace, groups: review.groups, resources: review.resources)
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

    // MARK: Groups (RS-007)

    static let maxGroupTitleLength = 60

    /// Returns an error message, or nil on success.
    func addGroup(named title: String) async -> String? {
        guard let id = selectedWorkspaceID else { return nil }
        guard let title = Self.validGroupTitle(title) else { return "Enter a group name of up to \(Self.maxGroupTitleLength) characters." }
        await saveLayout(groups + [ResourceGroup(workspaceID: id, title: title, sortOrder: groups.count)], resources)
        return nil
    }

    func renameGroup(_ group: ResourceGroup, to title: String) async -> String? {
        guard let title = Self.validGroupTitle(title) else { return "Enter a group name of up to \(Self.maxGroupTitleLength) characters." }
        await saveLayout(groups.map { $0.id == group.id ? ResourceGroup(id: $0.id, workspaceID: $0.workspaceID, title: title, sortOrder: $0.sortOrder) : $0 }, resources)
        return nil
    }

    /// The group's resources become ungrouped; nothing is removed.
    func deleteGroup(_ group: ResourceGroup) async {
        let ungrouped = resources.map { resource -> WorkspaceResource in
            var copy = resource
            if copy.groupID == group.id { copy.groupID = nil }
            return copy
        }
        await saveLayout(groups.filter { $0.id != group.id }, ungrouped)
    }

    func moveGroup(_ group: ResourceGroup, by offset: Int) async {
        guard let index = groups.firstIndex(where: { $0.id == group.id }) else { return }
        let target = min(max(index + offset, 0), groups.count - 1)
        guard target != index else { return }
        var reordered = groups
        reordered.swapAt(index, target)
        await saveLayout(reordered, resources)
    }

    func moveResources(_ ids: Set<UUID>, toGroup groupID: UUID?) async {
        let now = Date()
        await saveLayout(groups, resources.map { resource in
            guard ids.contains(resource.id) else { return resource }
            var copy = resource
            copy.groupID = groupID
            copy.updatedAt = now
            return copy
        })
    }

    /// Reorders resources within one group (nil for ungrouped).
    func moveResources(inGroup groupID: UUID?, from source: IndexSet, to destination: Int) {
        let known = Set(groups.map(\.id))
        func belongs(_ resource: WorkspaceResource) -> Bool {
            guard let id = groupID else { return resource.groupID.map { !known.contains($0) } ?? true }
            return resource.groupID == id
        }
        var section = resources.filter(belongs)
        section.move(fromOffsets: source, toOffset: destination)
        var iterator = section.makeIterator()
        let merged = resources.map { belongs($0) ? iterator.next()! : $0 }
        resources = merged.renumbered()
        Task { await saveResources(merged) }
    }

    func resources(inGroup groupID: UUID?) -> [WorkspaceResource] {
        let known = Set(groups.map(\.id))
        return resources.filter { resource in
            guard let id = groupID else { return resource.groupID.map { !known.contains($0) } ?? true }
            return resource.groupID == id
        }
    }

    private func saveLayout(_ newGroups: [ResourceGroup], _ newResources: [WorkspaceResource]) async {
        guard let id = selectedWorkspaceID else { return }
        await attempt("Could not save the groups") {
            let saved = try await service.replaceGroups(newGroups, resources: newResources, workspaceID: id)
            guard selectedWorkspaceID == id else { return }
            groups = saved.groups
            resources = saved.resources
        }
    }

    private static func validGroupTitle(_ title: String) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed.count > maxGroupTitleLength ? nil : trimmed
    }

    // MARK: Notes and preferred applications (RS-012, RS-013)

    static let maxNoteLength = 1_000

    func setNote(_ text: String, for id: UUID) async {
        let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxNoteLength))
        await saveResources(resources.map { resource in
            guard resource.id == id else { return resource }
            var copy = resource
            copy.note = trimmed.isEmpty ? nil : trimmed
            copy.updatedAt = Date()
            return copy
        })
    }

    func setPreferredApplication(_ bundleID: String?, for ids: Set<UUID>) async {
        await saveResources(resources.map { resource in
            guard ids.contains(resource.id), resource.isRelinkable else { return resource }
            var copy = resource
            copy.preferredApplicationBundleID = bundleID
            copy.updatedAt = Date()
            return copy
        })
    }

    /// Applications that can open the file or folder, for the Open With menu.
    func applicationsThatOpen(_ resource: WorkspaceResource) -> [(bundleID: String, name: String)] {
        guard let (path, _) = resource.relinkTarget else { return [] }
        let url = URL(fileURLWithPath: path)
        var seen: Set<String> = []
        return NSWorkspace.shared.urlsForApplications(toOpen: url).compactMap { appURL in
            guard let bundleID = Bundle(url: appURL)?.bundleIdentifier, seen.insert(bundleID).inserted else { return nil }
            return (bundleID, FileManager.default.displayName(atPath: appURL.path).replacingOccurrences(of: ".app", with: ""))
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        .prefix(15)
        .map { $0 }
    }

    func chooseOtherApplication(for resource: WorkspaceResource) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Choose"
        panel.message = "Choose the app that should open “\(resource.displayName)”."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let bundleID = Bundle(url: url)?.bundleIdentifier else {
            alert = AlertMessage(title: "Could not use this app", message: "It does not have a bundle identifier.")
            return
        }
        Task { await setPreferredApplication(bundleID, for: [resource.id]) }
    }

    // MARK: History and diagnostics (HI-004, HI-005)

    func showHistory() {
        guard selectedWorkspace != nil, !isPresentingModal else { return }
        isShowingHistory = true
        Task { await loadHistory() }
    }

    func loadHistory() async {
        guard let id = selectedWorkspaceID else { history = []; return }
        await attempt("Could not load the activation history") {
            history = try await repository.activations(workspaceID: id, limit: SQLiteStore.activationHistoryLimit)
        }
    }

    func showReport(fromHistory record: ActivationRecord) {
        isShowingHistory = false
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            reportToShow = record
        }
    }

    /// HI-006: the file has no names, paths, addresses, notes, or messages.
    func exportDiagnostics() async {
        await attempt("Could not export diagnostics") {
            var inputs: [DiagnosticsReport.Input] = []
            for workspace in workspaces {
                inputs.append(DiagnosticsReport.Input(
                    workspace: workspace,
                    resources: try await repository.fetchResources(workspaceID: workspace.id),
                    groupCount: try await repository.fetchGroups(workspaceID: workspace.id).count,
                    snapshotCount: try await repository.fetchSnapshots(workspaceID: workspace.id).count,
                    activations: try await repository.activations(workspaceID: workspace.id, limit: 10)
                ))
            }
            let info = Bundle.main.infoDictionary
            let os = ProcessInfo.processInfo.operatingSystemVersion
            #if arch(arm64)
            let architecture = "arm64"
            #else
            let architecture = "x86_64"
            #endif
            let report = DiagnosticsReport.build(
                app: .init(
                    version: info?["CFBundleShortVersionString"] as? String ?? "development",
                    build: info?["CFBundleVersion"] as? String ?? "-",
                    macOS: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
                    architecture: architecture,
                    sandboxed: !ApplicationCloser.canQuitOtherApps,
                    schemaVersion: (try? await (repository as? SQLiteStore)?.schemaVersion()) ?? 0
                ),
                inputs: inputs
            )
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "Context Diagnostics.json"
            panel.message = "Diagnostics contain counts and results only: no names, paths, web addresses, or notes."
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try report.encoded().write(to: url, options: .atomic)
        }
    }

    // MARK: Templates and sharing (§21)

    func saveAsTemplate(_ workspace: Workspace, name: String) async -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= Workspace.maxNameLength else { return "Enter a template name." }
        do {
            let list = try await repository.fetchResources(workspaceID: workspace.id)
            let workspaceGroups = try await repository.fetchGroups(workspaceID: workspace.id)
            let definition = try WorkspaceExportCodec.encode(workspace, resources: list, groups: workspaceGroups)
            try await repository.saveTemplate(WorkspaceTemplate(name: trimmed, definition: definition))
            templates = try await repository.fetchTemplates()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Creates a workspace from the template and opens it for editing.
    func createWorkspace(from template: WorkspaceTemplate) async {
        await attempt("Could not use the template") {
            let document = try WorkspaceExportCodec.decode(template.definition)
            var (workspace, templateGroups, templateResources) = WorkspaceExportCodec.makeWorkspace(from: document)
            workspace.name = template.name
            let created = try await service.createWorkspace(workspace, groups: templateGroups, resources: templateResources)
            try await reloadWorkspaces()
            selectedWorkspaceID = created.id
            editor = .edit(created)
        }
    }

    func deleteTemplate(_ template: WorkspaceTemplate) async {
        await attempt("Could not delete the template") {
            try await repository.deleteTemplate(id: template.id)
            templates = try await repository.fetchTemplates()
        }
    }

    /// Shares the workspace definition with the system share menu.
    func share(_ workspace: Workspace) async {
        await attempt("Could not share the workspace") {
            let list = try await repository.fetchResources(workspaceID: workspace.id)
            let workspaceGroups = try await repository.fetchGroups(workspaceID: workspace.id)
            let data = try WorkspaceExportCodec.encode(workspace, resources: list, groups: workspaceGroups)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Share-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(workspace.name.replacingOccurrences(of: "/", with: "-") + ".json")
            try data.write(to: file, options: .atomic)
            guard let view = NSApp.keyWindow?.contentView ?? NSApp.mainWindow?.contentView else { return }
            let anchor = NSRect(x: view.bounds.maxX - 120, y: view.bounds.maxY - 8, width: 1, height: 1)
            NSSharingServicePicker(items: [file]).show(relativeTo: anchor, of: view, preferredEdge: .minY)
        }
    }

    func copyActivationLink(for workspace: Workspace) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(URLCommand.activationURL(for: workspace.id).absoluteString, forType: .string)
    }

    // MARK: Closing a workspace

    /// Hides (or, outside the sandbox, quits) the workspace's running apps.
    func closeWorkspace(_ workspace: Workspace, quit: Bool) async {
        await attempt("Could not close the workspace") {
            let list = try await repository.fetchResources(workspaceID: workspace.id)
            var names: [String: String] = [:]
            for resource in list {
                if case .application(let bundleID, _) = resource.target { names[bundleID] = resource.displayName }
            }
            guard !names.isEmpty else {
                alert = AlertMessage(title: "Nothing to close", message: "This workspace has no applications.")
                return
            }
            let outcomes = await ApplicationCloser.close(bundleIDs: Array(names.keys), quit: quit)
            await refreshStatus()
            let stillOpen = outcomes.filter { $0.value == .stillOpen || $0.value == .failed }.compactMap { names[$0.key] }.sorted()
            let closed = outcomes.filter { $0.value == .hidden || $0.value == .quit }.count
            var message = "\(closed) \(closed == 1 ? "app" : "apps") \(quit ? "closed" : "hidden")."
            if !stillOpen.isEmpty {
                message += "\n\nStill open, possibly waiting for you to save: " + stillOpen.joined(separator: ", ")
            }
            message += "\n\nContext does not close documents or web pages."
            alert = AlertMessage(title: "“\(workspace.name)” closed", message: message)
        }
    }

    // MARK: Links (contextapp://)

    /// Handles links from Shortcuts, scripts, and other apps. Activation
    /// asks first unless the user allowed links to activate directly.
    func handle(url: URL) {
        guard hasLoaded else {
            pendingURLs.append(url)
            return
        }
        guard let command = URLCommand.parse(url) else {
            alert = AlertMessage(title: "Unrecognized link", message: url.absoluteString)
            return
        }
        MainWindow.show()
        switch command {
        case .palette:
            if !isShowingPalette, !isPresentingModal { toggleCommandPalette() }
        case .show(let reference):
            if let reference, let workspace = URLCommand.resolve(reference, in: workspaces) {
                selectedWorkspaceID = workspace.id
            }
        case .activate(let reference):
            guard let workspace = URLCommand.resolve(reference, in: workspaces) else {
                alert = AlertMessage(title: "Workspace not found", message: "No workspace matches \(url.absoluteString).")
                return
            }
            selectedWorkspaceID = workspace.id
            guard !isPresentingModal else { return }
            beginActivation(of: workspace, requireConfirmation: !Preferences.allowLinkActivation)
        }
    }

    // MARK: Export

    /// IM-001: writes a versioned definition; documents are not copied.
    func export(_ workspace: Workspace) async {
        await attempt("Could not export the workspace") {
            let list = try await repository.fetchResources(workspaceID: workspace.id)
            let workspaceGroups = try await repository.fetchGroups(workspaceID: workspace.id)
            let data = try WorkspaceExportCodec.encode(workspace, resources: list, groups: workspaceGroups)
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
