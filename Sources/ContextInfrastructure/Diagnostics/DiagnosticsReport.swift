import Foundation
import ContextDomain

/// HI-005, HI-006: a diagnostic export with no names, paths, addresses,
/// notes, or messages. It describes counts, types, and outcomes only.
public struct DiagnosticsReport: Codable, Sendable, Equatable {
    public struct AppInfo: Codable, Sendable, Equatable {
        public var version: String
        public var build: String
        public var macOS: String
        public var architecture: String
        public var sandboxed: Bool
        public var schemaVersion: Int

        public init(version: String, build: String, macOS: String, architecture: String, sandboxed: Bool, schemaVersion: Int) {
            self.version = version
            self.build = build
            self.macOS = macOS
            self.architecture = architecture
            self.sandboxed = sandboxed
            self.schemaVersion = schemaVersion
        }
    }

    public struct WorkspaceSummary: Codable, Sendable, Equatable {
        /// Position in the library, instead of the workspace's name.
        public var index: Int
        public var resourcesByType: [String: Int]
        public var resourcesByMode: [String: Int]
        public var groupCount: Int
        public var snapshotCount: Int
        public var isPinned: Bool
        public var isArchived: Bool
        public var activations: [ActivationSummary]
    }

    public struct ActivationSummary: Codable, Sendable, Equatable {
        public var startedAt: Date
        public var durationSeconds: Double?
        public var status: String
        public var results: [ResultSummary]
    }

    public struct ResultSummary: Codable, Sendable, Equatable {
        public var resourceType: String
        public var outcome: String
        public var windowOutcome: String?
    }

    public struct Input: Sendable {
        public var workspace: Workspace
        public var resources: [WorkspaceResource]
        public var groupCount: Int
        public var snapshotCount: Int
        public var activations: [ActivationRecord]

        public init(workspace: Workspace, resources: [WorkspaceResource], groupCount: Int, snapshotCount: Int, activations: [ActivationRecord]) {
            self.workspace = workspace
            self.resources = resources
            self.groupCount = groupCount
            self.snapshotCount = snapshotCount
            self.activations = activations
        }
    }

    public var generatedAt: Date
    public var app: AppInfo
    public var workspaces: [WorkspaceSummary]

    public static func build(app: AppInfo, inputs: [Input], generatedAt: Date = Date()) -> DiagnosticsReport {
        let summaries = inputs.enumerated().map { index, input in
            let types = Dictionary(input.resources.map { ($0.id, $0.type.rawValue) }, uniquingKeysWith: { first, _ in first })
            return WorkspaceSummary(
                index: index + 1,
                resourcesByType: Dictionary(input.resources.map { ($0.type.rawValue, 1) }, uniquingKeysWith: +),
                resourcesByMode: Dictionary(input.resources.map { ($0.mode.rawValue, 1) }, uniquingKeysWith: +),
                groupCount: input.groupCount,
                snapshotCount: input.snapshotCount,
                isPinned: input.workspace.isPinned,
                isArchived: input.workspace.isArchived,
                activations: input.activations.map { record in
                    ActivationSummary(
                        startedAt: record.startedAt,
                        durationSeconds: record.completedAt.map { $0.timeIntervalSince(record.startedAt) },
                        status: record.status.rawValue,
                        results: record.results.map {
                            ResultSummary(
                                resourceType: types[$0.resourceID] ?? "removed",
                                outcome: $0.outcome.rawValue,
                                windowOutcome: $0.windowOutcome?.rawValue
                            )
                        }
                    )
                }
            )
        }
        return DiagnosticsReport(generatedAt: generatedAt, app: app, workspaces: summaries)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }
}
