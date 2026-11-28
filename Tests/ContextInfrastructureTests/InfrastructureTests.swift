import Foundation
import Testing
@testable import ContextInfrastructure
import ContextApplication
import ContextDomain

func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("ContextTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func sampleResources(for workspace: Workspace) -> [WorkspaceResource] {
    [
        WorkspaceResource(workspaceID: workspace.id, displayName: "Safari",
                          target: .application(bundleID: "com.apple.Safari", lastKnownURL: nil), sortOrder: 0),
        WorkspaceResource(workspaceID: workspace.id, displayName: "Paper",
                          target: .file(bookmark: Data([9, 9]), lastKnownPath: "/Users/me/paper.tex"),
                          preferredApplicationBundleID: "com.example.Editor", mode: .optional, note: "Main draft",
                          sortOrder: 1),
        WorkspaceResource(workspaceID: workspace.id, displayName: "Search",
                          target: .url(URL(string: "https://example.com")!), mode: .manual, sortOrder: 2),
    ]
}

@Suite("SQLite store")
struct SQLiteStoreTests {
    @Test func migratesToLatestVersion() async throws {
        let store = try SQLiteStore.inMemory()
        #expect(try await store.schemaVersion() == Migrations.latestVersion)
    }

    @Test func persistsAcrossReopen() async throws {
        let path = try temporaryDirectory().appendingPathComponent("Context.sqlite").path
        let workspace = Workspace(name: "Paper", description: "Notes", accentColor: "#0A84FF", category: "Research", isPinned: true)
        let resources = sampleResources(for: workspace)
        do {
            let store = try SQLiteStore(path: path)
            try await store.insertWorkspace(workspace, resources: resources)
        }
        let reopened = try SQLiteStore(path: path)
        let loaded = try #require(try await reopened.fetchWorkspace(id: workspace.id))
        #expect(loaded.name == "Paper")
        #expect(loaded.category == "Research")
        #expect(loaded.isPinned)
        #expect(loaded.accentColor == "#0A84FF")
        #expect(abs(loaded.createdAt.timeIntervalSince(workspace.createdAt)) < 0.001)
        // Timestamps round-trip through seconds since 1970.
        #expect(try await reopened.fetchResources(workspaceID: workspace.id) == resources.map {
            var copy = $0
            copy.createdAt = Date(timeIntervalSince1970: $0.createdAt.timeIntervalSince1970)
            copy.updatedAt = Date(timeIntervalSince1970: $0.updatedAt.timeIntervalSince1970)
            return copy
        })
    }

    @Test func updatesAndReordersWorkspaces() async throws {
        let store = try SQLiteStore.inMemory()
        let a = Workspace(name: "A", sortOrder: 0)
        let b = Workspace(name: "B", sortOrder: 1)
        try await store.insertWorkspace(a, resources: [])
        try await store.insertWorkspace(b, resources: [])

        var renamed = a
        renamed.name = "A2"
        renamed.isArchived = true
        try await store.updateWorkspace(renamed)
        try await store.reorderWorkspaces([b.id, a.id])

        let all = try await store.fetchWorkspaces()
        #expect(all.map(\.name) == ["B", "A2"])
        #expect(all[1].isArchived)
        #expect(try await store.nextWorkspaceSortOrder() == 2)
    }

    @Test func replaceResourcesRemovesAndReorders() async throws {
        let store = try SQLiteStore.inMemory()
        let workspace = Workspace(name: "W")
        let resources = sampleResources(for: workspace)
        try await store.insertWorkspace(workspace, resources: resources)

        var kept = [resources[2], resources[0]].renumbered()
        kept[0].displayName = "Renamed"
        try await store.replaceResources(kept, workspaceID: workspace.id)

        let loaded = try await store.fetchResources(workspaceID: workspace.id)
        #expect(loaded.map(\.id) == [resources[2].id, resources[0].id])
        #expect(loaded[0].displayName == "Renamed")
        #expect(try await store.resourceCounts() == [workspace.id: 2])
    }

    @Test func rejectsResourcesFromAnotherWorkspace() async throws {
        let store = try SQLiteStore.inMemory()
        let workspace = Workspace(name: "W")
        try await store.insertWorkspace(workspace, resources: [])
        let foreign = sampleResources(for: Workspace(name: "Other"))
        await #expect(throws: RepositoryError.mismatchedWorkspace) {
            try await store.replaceResources(foreign, workspaceID: workspace.id)
        }
    }

    @Test func deletingWorkspaceCascades() async throws {
        let store = try SQLiteStore.inMemory()
        let workspace = Workspace(name: "W")
        try await store.insertWorkspace(workspace, resources: sampleResources(for: workspace))
        try await store.saveActivation(record(for: workspace, at: Date()))

        try await store.deleteWorkspace(id: workspace.id)

        #expect(try await store.fetchWorkspace(id: workspace.id) == nil)
        #expect(try await store.fetchResources(workspaceID: workspace.id).isEmpty)
        #expect(try await store.latestActivation(workspaceID: workspace.id) == nil)
    }

    @Test func activationHistoryUpdatesWorkspaceAndIsBounded() async throws {
        let store = try SQLiteStore.inMemory()
        let workspace = Workspace(name: "W")
        try await store.insertWorkspace(workspace, resources: [])

        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let total = SQLiteStore.activationHistoryLimit + 5
        for index in 0..<total {
            try await store.saveActivation(record(for: workspace, at: base.addingTimeInterval(Double(index))))
        }

        let records = try await store.activations(workspaceID: workspace.id, limit: 1_000)
        #expect(records.count == SQLiteStore.activationHistoryLimit)
        let latest = try #require(try await store.latestActivation(workspaceID: workspace.id))
        #expect(latest.startedAt == base.addingTimeInterval(Double(total - 1)))
        #expect(latest.results.first?.outcome == .requested)
        #expect(try await store.fetchWorkspace(id: workspace.id)?.lastActivatedAt == latest.startedAt)
    }

    @Test func rejectsDatabaseFromNewerVersion() throws {
        let path = try temporaryDirectory().appendingPathComponent("Context.sqlite").path
        let connection = try SQLiteConnection(path: path)
        try connection.execute("PRAGMA user_version = 999")
        #expect(throws: SQLiteError.self) { try SQLiteStore(path: path) }
    }

    private func record(for workspace: Workspace, at date: Date) -> ActivationRecord {
        ActivationRecord(
            workspaceID: workspace.id, startedAt: date, completedAt: date, status: .completed,
            results: [ResourceActivationResult(resourceID: UUID(), displayName: "x", outcome: .requested, startedAt: date)]
        )
    }
}

@Suite("Workspace service with SQLite")
struct WorkspaceServiceIntegrationTests {
    @Test func duplicatesWorkspaceWithResources() async throws {
        let store = try SQLiteStore.inMemory()
        let service = WorkspaceService(repository: store)
        let original = try await service.createWorkspace(Workspace(name: "Paper", isPinned: true))
        try await service.replaceResources(
            sampleResources(for: original), workspaceID: original.id
        )

        let copy = try await service.duplicateWorkspace(id: original.id)
        let copiedResources = try await store.fetchResources(workspaceID: copy.id)

        #expect(copy.name == "Paper copy")
        #expect(!copy.isPinned)
        #expect(copy.sortOrder == original.sortOrder + 1)
        #expect(copiedResources.map(\.target) == sampleResources(for: original).map(\.target))
        #expect(Set(copiedResources.map(\.id)).isDisjoint(with: sampleResources(for: original).map(\.id)))
    }

    @Test func createValidatesInput() async throws {
        let service = WorkspaceService(repository: try SQLiteStore.inMemory())
        await #expect(throws: ValidationError.emptyName) {
            try await service.createWorkspace(Workspace(name: " "))
        }
    }
}

@Suite("Export format")
struct WorkspaceExportTests {
    @Test func roundTrips() throws {
        let workspace = Workspace(name: "Paper", description: "Draft", icon: "doc.text", accentColor: "#FF9F0A", category: "Research")
        let resources = sampleResources(for: workspace)
        let data = try WorkspaceExportCodec.encode(workspace, resources: resources)
        let document = try WorkspaceExportCodec.decode(data)

        #expect(document.formatVersion == WorkspaceExportDocument.currentVersion)
        #expect(document.workspace.name == "Paper")
        #expect(document.workspace.category == "Research")
        #expect(document.resources.map(\.target) == resources.map(\.target))
        #expect(document.resources[1].note == "Main draft")
        #expect(document.resources[2].mode == .manual)
    }

    @Test func rejectsOtherFiles() {
        #expect(throws: WorkspaceExportError.unrecognizedFormat) {
            try WorkspaceExportCodec.decode(Data(#"{"hello":"world"}"#.utf8))
        }
    }

    @Test func rejectsNewerVersions() throws {
        var object = try exportObject()
        object["formatVersion"] = 99
        #expect(throws: WorkspaceExportError.unsupportedVersion(99)) {
            try WorkspaceExportCodec.decode(JSONSerialization.data(withJSONObject: object))
        }
    }

    @Test func rejectsUnsafeURLs() throws {
        var object = try exportObject()
        object["resources"] = [[
            "displayName": "Bad", "mode": "required",
            "target": ["type": "url", "url": "javascript:alert(1)"],
        ]]
        #expect(throws: WorkspaceExportError.self) {
            try WorkspaceExportCodec.decode(JSONSerialization.data(withJSONObject: object))
        }
    }

    private func exportObject() throws -> [String: Any] {
        let data = try WorkspaceExportCodec.encode(Workspace(name: "W"), resources: [])
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

@Suite("File access and system activators")
struct FileAccessTests {
    @Test func documentAvailabilityTracksTheFile() async throws {
        let file = try temporaryDirectory().appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: file)
        let factory = ResourceFactory()
        let resource = try factory.makeResource(from: file, workspaceID: UUID())
        #expect(resource.type == .file)
        #expect(resource.displayName == "notes.txt")

        let activator = DocumentActivator()
        #expect(await activator.availability(of: resource) == .available)

        try FileManager.default.removeItem(at: file)
        #expect(await activator.availability(of: resource) == .missing)
    }

    @Test func foldersAndApplicationsAreRecognized() throws {
        let factory = ResourceFactory()
        let folder = try factory.makeResource(from: try temporaryDirectory(), workspaceID: UUID())
        #expect(folder.type == .folder)

        let app = try factory.makeResource(from: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), workspaceID: UUID())
        #expect(app.target == .application(bundleID: "com.apple.TextEdit", lastKnownURL: URL(fileURLWithPath: "/System/Applications/TextEdit.app")))
        #expect(app.displayName == "TextEdit")
    }

    @Test func urlResourcesAreValidated() throws {
        let factory = ResourceFactory()
        let resource = try factory.makeURLResource("example.com/docs", workspaceID: UUID())
        #expect(resource.displayName == "example.com")
        #expect(throws: ValidationError.self) { try factory.makeURLResource("javascript:alert(1)", workspaceID: UUID()) }
    }

    @Test func applicationAvailability() async {
        let activator = ApplicationActivator()
        let installed = WorkspaceResource(workspaceID: UUID(), displayName: "Finder",
                                          target: .application(bundleID: "com.apple.finder", lastKnownURL: nil))
        let missing = WorkspaceResource(workspaceID: UUID(), displayName: "Nope",
                                        target: .application(bundleID: "invalid.context.tests.nope", lastKnownURL: nil))
        #expect(await activator.availability(of: installed) == .available)
        #expect(await activator.availability(of: missing) == .applicationNotInstalled)
    }
}
