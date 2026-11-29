import Foundation
import Testing
@testable import ContextInfrastructure
import ContextApplication
import ContextDomain

@Suite("Import")
struct ImportTests {
    @Test func importCreatesFreshIdentifiersInOrder() async throws {
        let original = Workspace(name: "Paper", description: "Draft", icon: "doc.text", accentColor: "#FF9F0A", category: "Research")
        let resources = sampleResources(for: original)
        let data = try WorkspaceExportCodec.encode(original, resources: resources)

        let document = try WorkspaceExportCodec.decode(data)
        let (workspace, _, imported) = WorkspaceExportCodec.makeWorkspace(from: document)

        #expect(workspace.id != original.id)
        #expect(workspace.name == "Paper")
        #expect(workspace.category == "Research")
        #expect(workspace.icon == "doc.text")
        #expect(imported.allSatisfy { $0.workspaceID == workspace.id })
        #expect(Set(imported.map(\.id)).isDisjoint(with: resources.map(\.id)))
        #expect(imported.map(\.target) == resources.map(\.target))
        #expect(imported.map(\.sortOrder) == [0, 1, 2])

        // The result can be saved through the normal use case.
        let store = try SQLiteStore.inMemory()
        let saved = try await WorkspaceService(repository: store).createWorkspace(workspace, resources: imported)
        #expect(try await store.fetchResources(workspaceID: saved.id).count == 3)
    }

    @Test func oversizedIconFallsBackToDefault() throws {
        let data = try WorkspaceExportCodec.encode(Workspace(name: "W", icon: String(repeating: "x", count: 500)), resources: [])
        let (workspace, _, _) = WorkspaceExportCodec.makeWorkspace(from: try WorkspaceExportCodec.decode(data))
        #expect(workspace.icon == Workspace.defaultIcon)
    }

    @Test func rejectsIntegrationTargets() throws {
        let workspace = Workspace(name: "W")
        let resource = WorkspaceResource(workspaceID: workspace.id, displayName: "Profile",
                                         target: .integration(id: "x", configVersion: 1, config: Data()))
        let data = try WorkspaceExportCodec.encode(workspace, resources: [resource])
        #expect(throws: WorkspaceExportError.self) { try WorkspaceExportCodec.decode(data) }
    }
}

@Suite("Relinking")
struct RelinkTests {
    @Test func relinksFileToNewLocation() async throws {
        let directory = try temporaryDirectory()
        let old = directory.appendingPathComponent("draft.tex")
        try Data("a".utf8).write(to: old)
        let factory = ResourceFactory()
        var resource = try factory.makeResource(from: old, workspaceID: UUID())
        resource.mode = .optional
        resource.note = "keep me"
        try FileManager.default.removeItem(at: old)
        #expect(await DocumentActivator().availability(of: resource) == .missing)

        let moved = directory.appendingPathComponent("final.tex")
        try Data("b".utf8).write(to: moved)
        let relinked = try factory.relinked(resource, to: moved)

        #expect(relinked.id == resource.id)
        #expect(relinked.mode == .optional)
        #expect(relinked.note == "keep me")
        #expect(relinked.displayName == "final.tex")
        #expect(await DocumentActivator().availability(of: relinked) == .available)
    }

    @Test func keepsCustomNames() throws {
        let directory = try temporaryDirectory()
        let file = directory.appendingPathComponent("a.txt")
        try Data().write(to: file)
        let factory = ResourceFactory()
        var resource = try factory.makeResource(from: file, workspaceID: UUID())
        resource.displayName = "Reading list"
        #expect(try factory.relinked(resource, to: file).displayName == "Reading list")
    }

    @Test func refusesWrongKindAndNonFileResources() throws {
        let directory = try temporaryDirectory()
        let file = directory.appendingPathComponent("a.txt")
        try Data().write(to: file)
        let factory = ResourceFactory()
        let fileResource = try factory.makeResource(from: file, workspaceID: UUID())
        let folderResource = try factory.makeResource(from: directory, workspaceID: UUID())

        #expect(throws: ResourceFactoryError.wrongKind(expected: "a file")) { try factory.relinked(fileResource, to: directory) }
        #expect(throws: ResourceFactoryError.wrongKind(expected: "a folder")) { try factory.relinked(folderResource, to: file) }
        let web = try factory.makeURLResource("example.com", workspaceID: UUID())
        #expect(throws: ResourceFactoryError.notRelinkable) { try factory.relinked(web, to: file) }
    }
}

@Suite("Relink matcher")
struct RelinkMatcherTests {
    /// Builds <root>/Documents/Paper/{draft.tex, figures/} and returns root.
    private func makeTree() throws -> URL {
        let root = try temporaryDirectory()
        let paper = root.appendingPathComponent("Documents/Paper")
        try FileManager.default.createDirectory(at: paper.appendingPathComponent("figures"), withIntermediateDirectories: true)
        try Data().write(to: paper.appendingPathComponent("draft.tex"))
        try Data().write(to: root.appendingPathComponent("draft.tex")) // a decoy with the same name
        return root
    }

    @Test func prefersTheLongestMatchingPath() throws {
        let root = try makeTree()
        let match = RelinkMatcher.match(lastKnownPath: "/Users/old/Documents/Paper/draft.tex", isFolder: false, in: root)
        #expect(match?.standardizedFileURL == root.appendingPathComponent("Documents/Paper/draft.tex").standardizedFileURL)
    }

    @Test func chosenFolderCanStandInForTheOldOne() throws {
        let paper = try makeTree().appendingPathComponent("Documents/Paper")
        #expect(RelinkMatcher.match(lastKnownPath: "/Users/old/Paper/draft.tex", isFolder: false, in: paper)
            == paper.appendingPathComponent("draft.tex"))
        #expect(RelinkMatcher.match(lastKnownPath: "/Users/old/Paper", isFolder: true, in: paper) == paper)
    }

    @Test func matchesFoldersOnlyAsFolders() throws {
        let documents = try makeTree().appendingPathComponent("Documents")
        #expect(RelinkMatcher.match(lastKnownPath: "/x/Paper/figures", isFolder: true, in: documents)
            == documents.appendingPathComponent("Paper/figures"))
        #expect(RelinkMatcher.match(lastKnownPath: "/x/Paper/figures", isFolder: false, in: documents) == nil)
        #expect(RelinkMatcher.match(lastKnownPath: "/x/Paper/draft.tex", isFolder: true, in: documents) == nil)
    }

    @Test func doesNotSearchSubfoldersRecursively() throws {
        // Only trailing parts of the old path are tried, never a deep scan.
        #expect(RelinkMatcher.match(lastKnownPath: "/x/Paper/figures", isFolder: true, in: try makeTree()) == nil)
    }

    @Test func returnsNilWhenNothingMatches() throws {
        #expect(RelinkMatcher.match(lastKnownPath: "/x/missing.pdf", isFolder: false, in: try makeTree()) == nil)
        #expect(RelinkMatcher.match(lastKnownPath: "/", isFolder: true, in: try makeTree()) == nil)
    }
}
