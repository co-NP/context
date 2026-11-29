import Foundation
import Testing
@testable import ContextApplication
@testable import ContextInfrastructure
import ContextDomain

@Suite("Links")
struct URLCommandTests {
    @Test func parsesCommands() throws {
        let id = UUID()
        #expect(URLCommand.parse(URL(string: "contextapp://activate?id=\(id.uuidString)")!) == .activate(.id(id)))
        #expect(URLCommand.parse(URL(string: "contextapp://activate?name=Graph%20Coloring%20Paper")!) == .activate(.name("Graph Coloring Paper")))
        #expect(URLCommand.parse(URL(string: "contextapp://show")!) == .show(nil))
        #expect(URLCommand.parse(URL(string: "contextapp://show?name=Thesis")!) == .show(.name("Thesis")))
        #expect(URLCommand.parse(URL(string: "CONTEXTAPP://palette")!) == .palette)
    }

    @Test func rejectsUnknownOrIncompleteLinks() {
        #expect(URLCommand.parse(URL(string: "contextapp://activate")!) == nil)
        #expect(URLCommand.parse(URL(string: "contextapp://delete?name=x")!) == nil)
        #expect(URLCommand.parse(URL(string: "https://activate?name=x")!) == nil)
        #expect(URLCommand.parse(URL(string: "contextapp://activate?id=not-a-uuid")!) == nil)
    }

    @Test func activationLinksRoundTrip() {
        let id = UUID()
        #expect(URLCommand.parse(URLCommand.activationURL(for: id)) == .activate(.id(id)))
    }

    @Test func resolvesByIDOrNameIgnoringCase() {
        let a = Workspace(name: "Graph Coloring Paper")
        let b = Workspace(name: "Café Notes")
        #expect(URLCommand.resolve(.id(b.id), in: [a, b]) == b)
        #expect(URLCommand.resolve(.name("graph coloring paper"), in: [a, b]) == a)
        #expect(URLCommand.resolve(.name("cafe notes"), in: [a, b]) == b)
        #expect(URLCommand.resolve(.name("graph"), in: [a, b]) == nil)
    }
}

@Suite("Diagnostics")
struct DiagnosticsTests {
    @Test func containsNoNamesPathsOrMessages() throws {
        let workspace = Workspace(name: "Secret Project", description: "Private notes", category: "Confidential")
        let resources = [
            WorkspaceResource(workspaceID: workspace.id, displayName: "salary.xlsx",
                              target: .file(bookmark: Data(), lastKnownPath: "/Users/someone/Private/salary.xlsx"),
                              note: "do not share"),
            WorkspaceResource(workspaceID: workspace.id, displayName: "Bank",
                              target: .url(URL(string: "https://bank.example/account/123")!), mode: .optional),
        ]
        let record = ActivationRecord(
            workspaceID: workspace.id, startedAt: Date(timeIntervalSince1970: 0), completedAt: Date(timeIntervalSince1970: 2),
            status: .completedWithIssues,
            results: [
                ResourceActivationResult(resourceID: resources[0].id, displayName: "salary.xlsx", outcome: .unavailable,
                                         message: "Could not open /Users/someone/Private/salary.xlsx", startedAt: Date()),
                ResourceActivationResult(resourceID: UUID(), displayName: "Old item", outcome: .requested, startedAt: Date()),
            ]
        )
        let report = DiagnosticsReport.build(
            app: .init(version: "0.1.0", build: "1", macOS: "27.2", architecture: "arm64", sandboxed: true, schemaVersion: 2),
            inputs: [.init(workspace: workspace, resources: resources, groupCount: 1, snapshotCount: 3, activations: [record])]
        )
        let text = String(decoding: try report.encoded(), as: UTF8.self)

        for secret in ["Secret", "Private", "Confidential", "salary", "someone", "bank.example", "do not share", "Old item", "Could not open"] {
            #expect(!text.contains(secret), "diagnostics leaked “\(secret)”")
        }
        let summary = try #require(report.workspaces.first)
        #expect(summary.resourcesByType == ["file": 1, "url": 1])
        #expect(summary.resourcesByMode == ["required": 1, "optional": 1])
        #expect(summary.activations.first?.durationSeconds == 2)
        #expect(summary.activations.first?.results.map(\.resourceType) == ["file", "removed"])
    }
}
