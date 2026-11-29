import Foundation
import Testing
@testable import ContextApplication
@testable import ContextInfrastructure
import ContextDomain

private func url(_ name: String) -> ResourceTarget { .url(URL(string: "https://example.com/\(name)")!) }

@Suite("Resource groups")
struct ResourceGroupTests {
    @Test func displayOrderPutsUngroupedFirstThenGroupsInOrder() {
        let workspaceID = UUID()
        let references = ResourceGroup(workspaceID: workspaceID, title: "References", sortOrder: 1)
        let manuscript = ResourceGroup(workspaceID: workspaceID, title: "Manuscript", sortOrder: 0)
        let resources = [
            WorkspaceResource(workspaceID: workspaceID, groupID: references.id, displayName: "r1", target: url("r1"), sortOrder: 0),
            WorkspaceResource(workspaceID: workspaceID, displayName: "u1", target: url("u1"), sortOrder: 1),
            WorkspaceResource(workspaceID: workspaceID, groupID: manuscript.id, displayName: "m1", target: url("m1"), sortOrder: 2),
            WorkspaceResource(workspaceID: workspaceID, groupID: UUID(), displayName: "orphan", target: url("o"), sortOrder: 3),
        ]
        let ordered = ResourceOrdering.displayOrder(resources, groups: [references, manuscript])
        #expect(ordered.map(\.displayName) == ["u1", "orphan", "m1", "r1"])
    }

    @Test func removingAGroupUngroupsItsResources() async throws {
        let store = try SQLiteStore.inMemory()
        let service = WorkspaceService(repository: store)
        let workspace = try await service.createWorkspace(Workspace(name: "W"))
        let group = ResourceGroup(workspaceID: workspace.id, title: "Reading")
        let resource = WorkspaceResource(workspaceID: workspace.id, groupID: group.id, displayName: "Paper", target: url("p"))
        try await service.replaceGroups([group], resources: [resource], workspaceID: workspace.id)
        #expect(try await store.fetchResources(workspaceID: workspace.id).first?.groupID == group.id)

        let result = try await service.replaceGroups([], resources: [resource], workspaceID: workspace.id)
        #expect(result.resources.first?.groupID == nil)
        #expect(try await store.fetchGroups(workspaceID: workspace.id).isEmpty)
        #expect(try await store.fetchResources(workspaceID: workspace.id).first?.groupID == nil)
    }

    @Test func duplicateCopiesGroups() async throws {
        let store = try SQLiteStore.inMemory()
        let service = WorkspaceService(repository: store)
        let workspace = try await service.createWorkspace(Workspace(name: "W"))
        let group = ResourceGroup(workspaceID: workspace.id, title: "Reading")
        let resource = WorkspaceResource(workspaceID: workspace.id, groupID: group.id, displayName: "Paper", target: url("p"))
        try await service.replaceGroups([group], resources: [resource], workspaceID: workspace.id)

        let copy = try await service.duplicateWorkspace(id: workspace.id)
        let copiedGroups = try await store.fetchGroups(workspaceID: copy.id)
        let copiedResources = try await store.fetchResources(workspaceID: copy.id)
        #expect(copiedGroups.map(\.title) == ["Reading"])
        #expect(copiedGroups.first?.id != group.id)
        #expect(copiedResources.first?.groupID == copiedGroups.first?.id)
    }

    @Test func snapshotsRestoreGroupMembershipWhenTheGroupExists() async throws {
        let store = try SQLiteStore.inMemory()
        let service = WorkspaceService(repository: store)
        let snapshots = SnapshotService(workspaces: store, snapshots: store)
        let workspace = try await service.createWorkspace(Workspace(name: "W"))
        let kept = ResourceGroup(workspaceID: workspace.id, title: "Kept", sortOrder: 0)
        let removed = ResourceGroup(workspaceID: workspace.id, title: "Removed", sortOrder: 1)
        let a = WorkspaceResource(workspaceID: workspace.id, groupID: kept.id, displayName: "a", target: url("a"))
        let b = WorkspaceResource(workspaceID: workspace.id, groupID: removed.id, displayName: "b", target: url("b"))
        try await service.replaceGroups([kept, removed], resources: [a, b], workspaceID: workspace.id)
        let snapshot = try await snapshots.capture(workspaceID: workspace.id, name: "S")

        try await service.replaceGroups([kept], resources: [a, b], workspaceID: workspace.id)
        let restored = try await snapshots.restore(snapshotID: snapshot.id).resources

        #expect(restored.first { $0.displayName == "a" }?.groupID == kept.id)
        #expect(restored.first { $0.displayName == "b" }?.groupID == nil)
    }

    @Test func exportCarriesGroupsByTitle() throws {
        let workspace = Workspace(name: "W")
        let group = ResourceGroup(workspaceID: workspace.id, title: "Manuscript")
        let resources = [
            WorkspaceResource(workspaceID: workspace.id, groupID: group.id, displayName: "a", target: url("a"), sortOrder: 0),
            WorkspaceResource(workspaceID: workspace.id, displayName: "b", target: url("b"), sortOrder: 1),
        ]
        let data = try WorkspaceExportCodec.encode(workspace, resources: resources, groups: [group])
        let (imported, groups, importedResources) = WorkspaceExportCodec.makeWorkspace(from: try WorkspaceExportCodec.decode(data))

        #expect(groups.map(\.title) == ["Manuscript"])
        #expect(groups.allSatisfy { $0.workspaceID == imported.id })
        #expect(importedResources.first { $0.displayName == "a" }?.groupID == groups.first?.id)
        #expect(importedResources.first { $0.displayName == "b" }?.groupID == nil)
    }
}

@Suite("Templates and migrations")
struct TemplateTests {
    @Test func migratesAVersionOneDatabase() async throws {
        let path = try temporaryDirectory().appendingPathComponent("Context.sqlite").path
        let connection = try SQLiteConnection(path: path)
        try connection.execute(Migrations.all[0].sql)
        try connection.execute("PRAGMA user_version = 1")
        try connection.run("INSERT INTO workspaces (id, name, icon, created_at, updated_at) VALUES ('\(UUID().uuidString)', 'Old', 'x', 0, 0)")

        let store = try SQLiteStore(path: path)
        #expect(Migrations.latestVersion == 2)
        #expect(try await store.schemaVersion() == 2)
        #expect(try await store.fetchWorkspaces().map(\.name) == ["Old"])
    }

    @Test func savesListsAndDeletesTemplates() async throws {
        let store = try SQLiteStore.inMemory()
        let b = WorkspaceTemplate(name: "beta", definition: Data("{}".utf8))
        let a = WorkspaceTemplate(name: "Alpha", definition: Data("{}".utf8))
        try await store.saveTemplate(b)
        try await store.saveTemplate(a)
        #expect(try await store.fetchTemplates().map(\.name) == ["Alpha", "beta"])

        var renamed = a
        renamed.name = "Gamma"
        try await store.saveTemplate(renamed)
        try await store.deleteTemplate(id: b.id)
        #expect(try await store.fetchTemplates().map(\.name) == ["Gamma"])
    }
}

@Suite("Bookmark refresh")
struct BookmarkRefreshTests {
    @Test func refreshesAfterAFileIsRenamed() throws {
        let directory = try temporaryDirectory()
        let original = directory.appendingPathComponent("draft.tex")
        try Data("x".utf8).write(to: original)
        let factory = ResourceFactory()
        let resource = try factory.makeResource(from: original, workspaceID: UUID())
        #expect(factory.refreshingBookmark(of: resource) == nil)

        let renamed = directory.appendingPathComponent("final.tex")
        try FileManager.default.moveItem(at: original, to: renamed)
        let refreshed = try #require(factory.refreshingBookmark(of: resource))
        guard case .file(_, let path) = refreshed.target else {
            Issue.record("Expected a file target")
            return
        }
        #expect(URL(fileURLWithPath: path).resolvingSymlinksInPath() == renamed.resolvingSymlinksInPath())
        #expect(factory.refreshingBookmark(of: refreshed) == nil)
    }
}
