import Foundation
import ContextDomain
import ContextApplication

/// Sample workspaces for development, created only when the app is
/// launched with `--seed-sample-data` and the library is empty.
enum SampleData {
    static let launchArgument = "--seed-sample-data"

    static func seed(using service: WorkspaceService) async throws {
        let samples: [(Workspace, [(String, ResourceTarget, ActivationMode)])] = [
            (
                Workspace(name: "Graph Coloring Paper", description: "A focused environment for the paper.",
                          icon: "function", accentColor: "#0A84FF", category: "Research", isPinned: true),
                [
                    ("TextEdit", .application(bundleID: "com.apple.TextEdit", lastKnownURL: nil), .required),
                    ("Preview", .application(bundleID: "com.apple.Preview", lastKnownURL: nil), .required),
                    ("Graph coloring", .url(URL(string: "https://en.wikipedia.org/wiki/Graph_coloring")!), .required),
                    ("arXiv: Combinatorics", .url(URL(string: "https://arxiv.org/list/math.CO/recent")!), .required),
                    ("Terminal", .application(bundleID: "com.apple.Terminal", lastKnownURL: nil), .optional),
                    ("Calendar", .application(bundleID: "com.apple.iCal", lastKnownURL: nil), .manual),
                ]
            ),
            (
                Workspace(name: "Algorithms Course", description: "Lecture materials and marks.",
                          icon: "graduationcap", accentColor: "#30D158", category: "Teaching"),
                [
                    ("Calendar", .application(bundleID: "com.apple.iCal", lastKnownURL: nil), .required),
                    ("Course notes", .url(URL(string: "https://en.wikipedia.org/wiki/Algorithm")!), .required),
                ]
            ),
            (
                Workspace(name: "Department Administration", description: "Policies, minutes, and forms.",
                          icon: "building.columns", accentColor: "#FF9F0A", category: "Administration"),
                [
                    ("Mail", .application(bundleID: "com.apple.mail", lastKnownURL: nil), .required),
                    ("Missing app (example)", .application(bundleID: "com.example.not-installed", lastKnownURL: nil), .optional),
                ]
            ),
        ]

        for (draft, items) in samples {
            let workspace = try await service.createWorkspace(draft)
            let resources = items.enumerated().map { index, item in
                WorkspaceResource(workspaceID: workspace.id, displayName: item.0, target: item.1, mode: item.2, sortOrder: index)
            }
            try await service.replaceResources(resources, workspaceID: workspace.id)
        }
    }
}
