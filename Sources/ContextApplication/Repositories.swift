import Foundation
import ContextDomain

public enum RepositoryError: Error, Equatable, Sendable, LocalizedError {
    case notFound
    case mismatchedWorkspace
    case corruptRecord(String)

    public var errorDescription: String? {
        switch self {
        case .notFound: "The workspace no longer exists."
        case .mismatchedWorkspace: "A resource belongs to a different workspace."
        case .corruptRecord(let detail): "Stored data could not be read: \(detail)"
        }
    }
}

public protocol WorkspaceRepository: Sendable {
    func fetchWorkspaces() async throws -> [Workspace]
    func fetchWorkspace(id: UUID) async throws -> Workspace?
    /// Inserts a workspace, its groups, and its resources in one transaction.
    func insertWorkspace(_ workspace: Workspace, groups: [ResourceGroup], resources: [WorkspaceResource]) async throws
    func updateWorkspace(_ workspace: Workspace) async throws
    /// Deletes the workspace with its resources, groups, snapshots, and
    /// activation records, in one transaction (§9.7).
    func deleteWorkspace(id: UUID) async throws
    func reorderWorkspaces(_ orderedIDs: [UUID]) async throws
    func nextWorkspaceSortOrder() async throws -> Int

    func fetchResources(workspaceID: UUID) async throws -> [WorkspaceResource]
    /// Replaces the workspace's resource list in one transaction.
    func replaceResources(_ resources: [WorkspaceResource], workspaceID: UUID) async throws
    func resourceCounts() async throws -> [UUID: Int]

    /// RS-007.
    func fetchGroups(workspaceID: UUID) async throws -> [ResourceGroup]
    /// Replaces the workspace's groups; resources in removed groups become ungrouped.
    func replaceGroups(_ groups: [ResourceGroup], workspaceID: UUID) async throws
}

extension WorkspaceRepository {
    public func insertWorkspace(_ workspace: Workspace, resources: [WorkspaceResource]) async throws {
        try await insertWorkspace(workspace, groups: [], resources: resources)
    }
}

public protocol TemplateRepository: Sendable {
    /// Alphabetical by name.
    func fetchTemplates() async throws -> [WorkspaceTemplate]
    func saveTemplate(_ template: WorkspaceTemplate) async throws
    func deleteTemplate(id: UUID) async throws
}

public protocol ActivationHistoryRepository: Sendable {
    /// Saves the record and updates the workspace's `lastActivatedAt`.
    func saveActivation(_ record: ActivationRecord) async throws
    func latestActivation(workspaceID: UUID) async throws -> ActivationRecord?
    func activations(workspaceID: UUID, limit: Int) async throws -> [ActivationRecord]
}

public protocol SnapshotRepository: Sendable {
    /// Newest first.
    func fetchSnapshots(workspaceID: UUID) async throws -> [WorkspaceSnapshot]
    func fetchSnapshot(id: UUID) async throws -> WorkspaceSnapshot?
    /// Inserts the snapshot, or replaces the one with the same identifier.
    func saveSnapshot(_ snapshot: WorkspaceSnapshot) async throws
    func deleteSnapshot(id: UUID) async throws
}
