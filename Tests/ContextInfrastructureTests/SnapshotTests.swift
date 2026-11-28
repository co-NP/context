import Foundation
import Testing
@testable import ContextApplication
import ContextDomain
import ContextInfrastructure

/// A clock that advances one second per reading, so snapshots sort predictably.
final class SteppingClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_800_000_000)

    func now() -> Date {
        lock.withLock {
            current = current.addingTimeInterval(1)
            return current
        }
    }
}

private func makeService() async throws -> (SQLiteStore, WorkspaceService, SnapshotService, Workspace) {
    let store = try SQLiteStore.inMemory()
    let clock = SteppingClock()
    let workspaces = WorkspaceService(repository: store, now: { clock.now() })
    let snapshots = SnapshotService(workspaces: store, snapshots: store, now: { clock.now() })
    let workspace = try await workspaces.createWorkspace(Workspace(name: "Paper"))
    try await workspaces.replaceResources(sampleResources(for: workspace), workspaceID: workspace.id)
    return (store, workspaces, snapshots, workspace)
}

@Suite("Snapshot domain")
struct SnapshotDomainTests {
    @Test func captureAndMakeResourcesRoundTrip() throws {
        let workspace = Workspace(name: "W")
        let resources = sampleResources(for: workspace)
        let snapshot = try WorkspaceSnapshot.capture(name: "  Draft ", workspaceID: workspace.id, resources: resources.reversed())

        #expect(snapshot.name == "Draft")
        let restored = snapshot.makeResources()
        #expect(restored.map(\.id) == resources.map(\.id))
        #expect(restored.map(\.target) == resources.map(\.target))
        #expect(restored.map(\.mode) == resources.map(\.mode))
        #expect(restored[1].preferredApplicationBundleID == "com.example.Editor")
        #expect(restored[1].note == "Main draft")
        #expect(restored.map(\.sortOrder) == [0, 1, 2])
    }

    @Test func rejectsEmptyNames() {
        #expect(throws: ValidationError.emptyName) {
            try WorkspaceSnapshot.capture(name: " ", workspaceID: UUID(), resources: [])
        }
    }

    @Test func duplicateResourceIDsGetNewIdentifiers() {
        let id = UUID()
        let state = SnapshotResourceState(resourceID: id, displayName: "x", target: .url(URL(string: "https://e.com")!), mode: .required, order: 0)
        var second = state
        second.order = 1
        let snapshot = WorkspaceSnapshot(workspaceID: UUID(), name: "S", resourceStates: [state, second])
        let ids = snapshot.makeResources().map(\.id)
        #expect(ids[0] == id)
        #expect(ids[1] != id)
    }

    @Test func backupNameStaysWithinLimit() {
        let long = String(repeating: "x", count: WorkspaceSnapshot.maxNameLength)
        #expect(SnapshotService.backupName(restoring: long).count <= WorkspaceSnapshot.maxNameLength)
        #expect(SnapshotService.backupName(restoring: "Draft") == "Before restoring “Draft”")
    }
}

@Suite("Snapshot service with SQLite")
struct SnapshotServiceTests {
    @Test func capturePersistsNewestFirst() async throws {
        let (store, _, snapshots, workspace) = try await makeService()
        let first = try await snapshots.capture(workspaceID: workspace.id, name: "First")
        let second = try await snapshots.capture(workspaceID: workspace.id, name: "Second")

        let all = try await snapshots.snapshots(workspaceID: workspace.id)
        #expect(all.map(\.id) == [second.id, first.id])
        #expect(all[0].resourceStates.count == 3)
        #expect(try await store.fetchSnapshot(id: first.id) == first)
    }

    @Test func updateReplacesContentsAndKeepsName() async throws {
        let (_, workspaces, snapshots, workspace) = try await makeService()
        let original = try await snapshots.capture(workspaceID: workspace.id, name: "Draft")
        try await workspaces.replaceResources(
            Array(sampleResources(for: workspace).prefix(1)), workspaceID: workspace.id
        )

        let updated = try await snapshots.update(snapshotID: original.id)

        #expect(updated.id == original.id)
        #expect(updated.name == "Draft")
        #expect(updated.resourceStates.count == 1)
        #expect(updated.createdAt > original.createdAt)
    }

    @Test func restoreReplacesResourcesAndSavesBackup() async throws {
        let (store, workspaces, snapshots, workspace) = try await makeService()
        let saved = try await snapshots.capture(workspaceID: workspace.id, name: "Full")
        let reduced = [
            WorkspaceResource(workspaceID: workspace.id, displayName: "Only",
                              target: .url(URL(string: "https://only.example")!)),
        ]
        try await workspaces.replaceResources(reduced, workspaceID: workspace.id)

        let result = try await snapshots.restore(snapshotID: saved.id)

        let current = try await store.fetchResources(workspaceID: workspace.id)
        #expect(current.map(\.target) == saved.resourceStates.map(\.target))
        #expect(result.backup.name == "Before restoring “Full”")
        #expect(result.backup.resourceStates.map(\.displayName) == ["Only"])
        #expect(try await snapshots.snapshots(workspaceID: workspace.id).map(\.id).contains(result.backup.id))
    }

    @Test func keepsOnlyRecentSnapshots() async throws {
        let (_, _, snapshots, workspace) = try await makeService()
        for index in 0..<(SnapshotService.retentionLimit + 3) {
            try await snapshots.capture(workspaceID: workspace.id, name: "S\(index)")
        }
        let all = try await snapshots.snapshots(workspaceID: workspace.id)
        #expect(all.count == SnapshotService.retentionLimit)
        #expect(all.first?.name == "S\(SnapshotService.retentionLimit + 2)")
        #expect(!all.contains { $0.name == "S0" })
    }

    @Test func restoringTheOldestSnapshotDoesNotPruneIt() async throws {
        let (_, _, snapshots, workspace) = try await makeService()
        let oldest = try await snapshots.capture(workspaceID: workspace.id, name: "Oldest")
        for index in 1..<SnapshotService.retentionLimit {
            try await snapshots.capture(workspaceID: workspace.id, name: "S\(index)")
        }

        try await snapshots.restore(snapshotID: oldest.id)

        let all = try await snapshots.snapshots(workspaceID: workspace.id)
        #expect(all.contains { $0.id == oldest.id })
        #expect(all.contains { $0.name == "Before restoring “Oldest”" })
    }

    @Test func renameAndDelete() async throws {
        let (_, _, snapshots, workspace) = try await makeService()
        let snapshot = try await snapshots.capture(workspaceID: workspace.id, name: "Old")
        try await snapshots.rename(snapshotID: snapshot.id, to: "New")
        #expect(try await snapshots.snapshots(workspaceID: workspace.id).first?.name == "New")

        try await snapshots.delete(snapshotID: snapshot.id)
        #expect(try await snapshots.snapshots(workspaceID: workspace.id).isEmpty)
    }

    @Test func deletingWorkspaceDeletesSnapshots() async throws {
        let (store, workspaces, snapshots, workspace) = try await makeService()
        let snapshot = try await snapshots.capture(workspaceID: workspace.id, name: "S")
        try await workspaces.deleteWorkspace(id: workspace.id)
        #expect(try await store.fetchSnapshot(id: snapshot.id) == nil)
    }

    @Test func captureForMissingWorkspaceFails() async throws {
        let (_, _, snapshots, _) = try await makeService()
        await #expect(throws: RepositoryError.notFound) {
            try await snapshots.capture(workspaceID: UUID(), name: "S")
        }
    }
}
