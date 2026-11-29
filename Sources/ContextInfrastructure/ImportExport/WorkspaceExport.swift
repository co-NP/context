import Foundation
import ContextDomain

/// Versioned, portable workspace definition (IM-001, IM-004). It describes
/// resources only and never contains document contents (IM-005).
public struct WorkspaceExportDocument: Codable, Sendable, Equatable {
    public static let formatIdentifier = "context.workspace"
    public static let currentVersion = 1

    public struct ExportedWorkspace: Codable, Sendable, Equatable {
        public var name: String
        public var description: String
        public var icon: String
        public var accentColor: String?
        public var category: String?
    }

    public struct ExportedResource: Codable, Sendable, Equatable {
        public var displayName: String
        /// File and folder targets carry their last known path, so a
        /// definition can be relinked on another Mac (§11.2).
        public var target: ResourceTarget
        public var preferredApplicationBundleID: String?
        public var mode: ActivationMode
        public var note: String?
        /// RS-007: the title of the resource's group, if any.
        public var group: String?
    }

    public var format: String
    public var formatVersion: Int
    public var exportedAt: Date
    public var workspace: ExportedWorkspace
    public var resources: [ExportedResource]
    /// Group titles in order. Optional, so older definitions still read.
    public var groups: [String]?
}

public enum WorkspaceExportError: Error, Equatable, LocalizedError {
    case unrecognizedFormat
    case unsupportedVersion(Int)
    case invalidWorkspace(String)
    case invalidResource(name: String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .unrecognizedFormat:
            "This file is not a Context workspace definition."
        case .unsupportedVersion(let version):
            "This workspace definition uses format version \(version), which this version of Context cannot read."
        case .invalidWorkspace(let reason):
            "The workspace definition is invalid: \(reason)"
        case .invalidResource(let name, let reason):
            "The resource “\(name)” is invalid: \(reason)"
        }
    }
}

public enum WorkspaceExportCodec {
    public static func encode(
        _ workspace: Workspace,
        resources: [WorkspaceResource],
        groups: [ResourceGroup] = [],
        exportedAt: Date = Date()
    ) throws -> Data {
        let titles = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0.title) })
        let document = WorkspaceExportDocument(
            format: WorkspaceExportDocument.formatIdentifier,
            formatVersion: WorkspaceExportDocument.currentVersion,
            exportedAt: exportedAt,
            workspace: .init(
                name: workspace.name,
                description: workspace.description,
                icon: workspace.icon,
                accentColor: workspace.accentColor,
                category: workspace.category
            ),
            resources: resources.sorted { $0.sortOrder < $1.sortOrder }.map {
                .init(
                    displayName: $0.displayName,
                    target: $0.target,
                    preferredApplicationBundleID: $0.preferredApplicationBundleID,
                    mode: $0.mode,
                    note: $0.note,
                    group: $0.groupID.flatMap { titles[$0] }
                )
            },
            groups: groups.isEmpty ? nil : groups.sorted { $0.sortOrder < $1.sortOrder }.map(\.title)
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(document)
    }

    /// Decodes and validates an untrusted definition (IM-003, §12).
    public static func decode(_ data: Data) throws -> WorkspaceExportDocument {
        struct Header: Decodable {
            var format: String
            var formatVersion: Int
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        guard let header = try? decoder.decode(Header.self, from: data),
              header.format == WorkspaceExportDocument.formatIdentifier
        else { throw WorkspaceExportError.unrecognizedFormat }
        guard (1...WorkspaceExportDocument.currentVersion).contains(header.formatVersion) else {
            throw WorkspaceExportError.unsupportedVersion(header.formatVersion)
        }

        let document = try decoder.decode(WorkspaceExportDocument.self, from: data)
        do {
            _ = try Workspace(
                name: document.workspace.name,
                accentColor: document.workspace.accentColor
            ).validated()
        } catch {
            throw WorkspaceExportError.invalidWorkspace(error.localizedDescription)
        }
        for resource in document.resources {
            try validate(resource)
        }
        return document
    }

    /// Largest definition Context will read; real ones are a few kilobytes.
    public static let maxImportSize = 5 * 1024 * 1024

    /// IM-002: a new workspace and resources with fresh identifiers, in the
    /// document's order. Call `decode` first so the document is validated.
    public static func makeWorkspace(
        from document: WorkspaceExportDocument,
        at date: Date = Date()
    ) -> (workspace: Workspace, groups: [ResourceGroup], resources: [WorkspaceResource]) {
        let icon = document.workspace.icon
        let workspace = Workspace(
            name: document.workspace.name,
            description: document.workspace.description,
            icon: (1...100).contains(icon.count) ? icon : Workspace.defaultIcon,
            accentColor: document.workspace.accentColor,
            category: document.workspace.category,
            createdAt: date
        )
        var groupTitles = document.groups ?? []
        for title in document.resources.compactMap(\.group) where !groupTitles.contains(title) {
            groupTitles.append(title)
        }
        let groups = groupTitles.enumerated().map { index, title in
            ResourceGroup(workspaceID: workspace.id, title: title, sortOrder: index)
        }
        let groupIDs = Dictionary(groups.map { ($0.title, $0.id) }, uniquingKeysWith: { first, _ in first })
        let resources = document.resources.enumerated().map { index, resource in
            WorkspaceResource(
                workspaceID: workspace.id,
                groupID: resource.group.flatMap { groupIDs[$0] },
                displayName: resource.displayName,
                target: resource.target,
                preferredApplicationBundleID: resource.preferredApplicationBundleID,
                mode: resource.mode,
                note: resource.note,
                sortOrder: index,
                createdAt: date
            )
        }
        return (workspace, groups, resources)
    }

    private static func validate(_ resource: WorkspaceExportDocument.ExportedResource) throws {
        let name = resource.displayName
        func fail(_ reason: String) -> WorkspaceExportError { .invalidResource(name: name, reason: reason) }

        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkspaceExportError.invalidResource(name: "(unnamed)", reason: "it has no name.")
        }
        switch resource.target {
        case .application(let bundleID, _):
            guard !bundleID.isEmpty else { throw fail("it has no bundle identifier.") }
        case .file(_, let path), .folder(_, let path):
            guard path.hasPrefix("/") else { throw fail("its path is not absolute.") }
        case .url(let url):
            do { try WebURL.validate(url) } catch { throw fail(error.localizedDescription) }
        case .integration:
            throw fail("integrations are not supported in this version.")
        }
    }
}
