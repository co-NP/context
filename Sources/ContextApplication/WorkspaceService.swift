import Foundation
import ContextDomain

/// Workspace use cases: validation and ordering rules on top of the repository.
public struct WorkspaceService: Sendable {
    private let repository: any WorkspaceRepository
    private let now: @Sendable () -> Date

    public init(repository: any WorkspaceRepository, now: @escaping @Sendable () -> Date = { Date() }) {
        self.repository = repository
        self.now = now
    }

    /// WS-001. The new workspace is placed after existing ones.
    public func createWorkspace(_ draft: Workspace, resources: [WorkspaceResource] = []) async throws -> Workspace {
        var workspace = try draft.validated()
        let timestamp = now()
        workspace.sortOrder = try await repository.nextWorkspaceSortOrder()
        workspace.createdAt = timestamp
        workspace.updatedAt = timestamp
        guard resources.allSatisfy({ $0.workspaceID == workspace.id }) else {
            throw RepositoryError.mismatchedWorkspace
        }
        try await repository.insertWorkspace(workspace, resources: resources.renumbered())
        return workspace
    }

    /// WS-002, WS-004, WS-006.
    public func updateWorkspace(_ workspace: Workspace) async throws -> Workspace {
        var validated = try workspace.validated()
        validated.updatedAt = now()
        try await repository.updateWorkspace(validated)
        return validated
    }

    /// WS-005. Confirmation is the caller's responsibility.
    public func deleteWorkspace(id: UUID) async throws {
        try await repository.deleteWorkspace(id: id)
    }

    /// WS-003: copies the workspace and its resource list.
    public func duplicateWorkspace(id: UUID) async throws -> Workspace {
        guard let original = try await repository.fetchWorkspace(id: id) else {
            throw RepositoryError.notFound
        }
        let resources = try await repository.fetchResources(workspaceID: id)
        let timestamp = now()
        let copy = Workspace(
            name: Self.copyName(for: original.name),
            description: original.description,
            icon: original.icon,
            accentColor: original.accentColor,
            category: original.category,
            sortOrder: try await repository.nextWorkspaceSortOrder(),
            createdAt: timestamp
        )
        // Groups are not copied yet, so copied resources are ungrouped.
        let copiedResources = resources.map {
            WorkspaceResource(
                workspaceID: copy.id,
                displayName: $0.displayName,
                target: $0.target,
                preferredApplicationBundleID: $0.preferredApplicationBundleID,
                mode: $0.mode,
                note: $0.note,
                sortOrder: $0.sortOrder,
                createdAt: timestamp
            )
        }
        try await repository.insertWorkspace(copy, resources: copiedResources.renumbered())
        return copy
    }

    /// WS-008.
    public func reorderWorkspaces(_ orderedIDs: [UUID]) async throws {
        try await repository.reorderWorkspaces(orderedIDs)
    }

    /// RS-001…RS-006: saves the list in its current order.
    @discardableResult
    public func replaceResources(_ resources: [WorkspaceResource], workspaceID: UUID) async throws -> [WorkspaceResource] {
        guard resources.allSatisfy({ $0.workspaceID == workspaceID }) else {
            throw RepositoryError.mismatchedWorkspace
        }
        let ordered = resources.renumbered()
        try await repository.replaceResources(ordered, workspaceID: workspaceID)
        return ordered
    }

    static func copyName(for name: String) -> String {
        let suffix = " copy"
        return String(name.prefix(Workspace.maxNameLength - suffix.count)) + suffix
    }
}
