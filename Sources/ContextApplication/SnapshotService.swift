import Foundation
import ContextDomain

/// Snapshot use cases (§6.3). A snapshot records a workspace's configured
/// resources, not the live session (§22).
public struct SnapshotService: Sendable {
    /// CP-004: snapshots kept per workspace.
    public static let retentionLimit = 20

    private let workspaces: any WorkspaceRepository
    private let snapshots: any SnapshotRepository
    private let windows: (any WindowLayoutService)?
    private let now: @Sendable () -> Date

    public init(
        workspaces: any WorkspaceRepository,
        snapshots: any SnapshotRepository,
        windows: (any WindowLayoutService)? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.workspaces = workspaces
        self.snapshots = snapshots
        self.windows = windows
        self.now = now
    }

    /// The window positions from the newest snapshot that has any.
    public func latestWindowLayouts(workspaceID: UUID) async throws -> [String: WindowMetadata] {
        try await snapshots.fetchSnapshots(workspaceID: workspaceID)
            .lazy.map(\.windowLayouts).first { !$0.isEmpty } ?? [:]
    }

    /// CP-007: adds window positions for running applications, when the
    /// window service is available.
    private func withWindowPositions(_ snapshot: WorkspaceSnapshot) async -> WorkspaceSnapshot {
        guard let windows, await windows.isAvailable() else { return snapshot }
        let bundleIDs = snapshot.resourceStates.compactMap { state -> String? in
            if case .application(let bundleID, _) = state.target { return bundleID }
            return nil
        }
        let layout = await windows.captureLayout(bundleIDs: bundleIDs)
        var copy = snapshot
        for index in copy.resourceStates.indices {
            if case .application(let bundleID, _) = copy.resourceStates[index].target {
                copy.resourceStates[index].windowMetadata = layout[bundleID.lowercased()]
            }
        }
        return copy
    }

    public func snapshots(workspaceID: UUID) async throws -> [WorkspaceSnapshot] {
        try await snapshots.fetchSnapshots(workspaceID: workspaceID)
    }

    /// CP-001, CP-003, CP-007.
    @discardableResult
    public func capture(workspaceID: UUID, name: String, includeWindows: Bool = false) async throws -> WorkspaceSnapshot {
        guard try await workspaces.fetchWorkspace(id: workspaceID) != nil else { throw RepositoryError.notFound }
        let resources = try await workspaces.fetchResources(workspaceID: workspaceID)
        var snapshot = try WorkspaceSnapshot.capture(name: name, workspaceID: workspaceID, resources: resources, at: now())
        if includeWindows { snapshot = await withWindowPositions(snapshot) }
        try await snapshots.saveSnapshot(snapshot)
        try await pruneSnapshots(workspaceID: workspaceID, keeping: nil)
        return snapshot
    }

    /// CP-002: replaces a snapshot's contents with the current resources,
    /// keeping its name.
    @discardableResult
    public func update(snapshotID: UUID) async throws -> WorkspaceSnapshot {
        guard let existing = try await snapshots.fetchSnapshot(id: snapshotID) else { throw RepositoryError.notFound }
        let resources = try await workspaces.fetchResources(workspaceID: existing.workspaceID)
        let captured = try WorkspaceSnapshot.capture(
            name: existing.name, workspaceID: existing.workspaceID, resources: resources, at: now()
        )
        var updated = WorkspaceSnapshot(
            id: existing.id,
            workspaceID: existing.workspaceID,
            name: existing.name,
            createdAt: captured.createdAt,
            resourceStates: captured.resourceStates
        )
        // A snapshot that had window positions keeps recording them.
        if !existing.windowLayouts.isEmpty { updated = await withWindowPositions(updated) }
        try await snapshots.saveSnapshot(updated)
        return updated
    }

    public func rename(snapshotID: UUID, to name: String) async throws {
        guard var snapshot = try await snapshots.fetchSnapshot(id: snapshotID) else { throw RepositoryError.notFound }
        snapshot.name = try WorkspaceSnapshot.validatedName(name)
        try await snapshots.saveSnapshot(snapshot)
    }

    public func delete(snapshotID: UUID) async throws {
        try await snapshots.deleteSnapshot(id: snapshotID)
    }

    public struct RestoreResult: Sendable {
        public let resources: [WorkspaceResource]
        /// The resources as they were before the restore, saved so the
        /// restore can be undone.
        public let backup: WorkspaceSnapshot
    }

    /// CP-005: saves the current resources as a backup snapshot, then
    /// replaces them with the snapshot's resources.
    @discardableResult
    public func restore(snapshotID: UUID) async throws -> RestoreResult {
        guard let snapshot = try await snapshots.fetchSnapshot(id: snapshotID) else { throw RepositoryError.notFound }
        let current = try await workspaces.fetchResources(workspaceID: snapshot.workspaceID)

        let backup = try WorkspaceSnapshot.capture(
            name: Self.backupName(restoring: snapshot.name),
            workspaceID: snapshot.workspaceID,
            resources: current,
            at: now()
        )
        try await snapshots.saveSnapshot(backup)

        let groupIDs = Set(try await workspaces.fetchGroups(workspaceID: snapshot.workspaceID).map(\.id))
        let restored = snapshot.makeResources(at: now(), existingGroupIDs: groupIDs)
        try await workspaces.replaceResources(restored, workspaceID: snapshot.workspaceID)
        try await pruneSnapshots(workspaceID: snapshot.workspaceID, keeping: snapshot.id)
        return RestoreResult(resources: restored, backup: backup)
    }

    static func backupName(restoring name: String) -> String {
        let prefix = "Before restoring “"
        let suffix = "”"
        let room = WorkspaceSnapshot.maxNameLength - prefix.count - suffix.count
        let shortened = name.count > room ? String(name.prefix(room - 1)) + "…" : name
        return prefix + shortened + suffix
    }

    /// Deletes the oldest snapshots beyond the limit, never the one named
    /// in `keeping`.
    private func pruneSnapshots(workspaceID: UUID, keeping protectedID: UUID?) async throws {
        let all = try await snapshots.fetchSnapshots(workspaceID: workspaceID)
        guard all.count > Self.retentionLimit else { return }
        var kept = 0
        for snapshot in all {
            if snapshot.id == protectedID || kept < Self.retentionLimit {
                if snapshot.id != protectedID { kept += 1 }
                continue
            }
            try await snapshots.deleteSnapshot(id: snapshot.id)
        }
    }
}
