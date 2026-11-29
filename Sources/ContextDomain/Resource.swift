import Foundation

public enum ResourceType: String, Codable, Sendable, CaseIterable {
    case application
    case file
    case folder
    case url
    case integration
}

/// How a resource takes part in activation (RS-008, RS-009, AC-013).
public enum ActivationMode: String, Codable, Sendable, CaseIterable {
    /// Opened on activation; a failure is reported as a failure.
    case required
    /// Handled by the optional-resource policy; a failure is a warning.
    case optional
    /// Listed but not opened during activation; opened on demand.
    case manual
}

/// Type-specific, validated target (§9.2).
public enum ResourceTarget: Sendable, Hashable {
    case application(bundleID: String, lastKnownURL: URL?)
    case file(bookmark: Data, lastKnownPath: String)
    case folder(bookmark: Data, lastKnownPath: String)
    case url(URL)
    case integration(id: String, configVersion: Int, config: Data)

    public var type: ResourceType {
        switch self {
        case .application: .application
        case .file: .file
        case .folder: .folder
        case .url: .url
        case .integration: .integration
        }
    }

    /// Identifies the thing a target points at, so the same item is not
    /// added to a workspace twice.
    public var identityKey: String {
        switch self {
        case .application(let bundleID, _): "application:\(bundleID.lowercased())"
        case .file(_, let path): "file:\(path)"
        case .folder(_, let path): "folder:\(path)"
        case .url(let url): "url:\(url.absoluteString)"
        case .integration(let id, _, let config): "integration:\(id):\(config.base64EncodedString())"
        }
    }
}

// Explicit coding keys keep the stored format stable and readable,
// independent of Swift's synthesized enum encoding.
extension ResourceTarget: Codable {
    private enum CodingKeys: String, CodingKey {
        case type, bundleID, lastKnownURL, bookmark, lastKnownPath, url, integrationID, configVersion, config
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(ResourceType.self, forKey: .type) {
        case .application:
            self = .application(
                bundleID: try c.decode(String.self, forKey: .bundleID),
                lastKnownURL: try c.decodeIfPresent(URL.self, forKey: .lastKnownURL)
            )
        case .file:
            self = .file(
                bookmark: try c.decode(Data.self, forKey: .bookmark),
                lastKnownPath: try c.decode(String.self, forKey: .lastKnownPath)
            )
        case .folder:
            self = .folder(
                bookmark: try c.decode(Data.self, forKey: .bookmark),
                lastKnownPath: try c.decode(String.self, forKey: .lastKnownPath)
            )
        case .url:
            self = .url(try c.decode(URL.self, forKey: .url))
        case .integration:
            self = .integration(
                id: try c.decode(String.self, forKey: .integrationID),
                configVersion: try c.decode(Int.self, forKey: .configVersion),
                config: try c.decode(Data.self, forKey: .config)
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(type, forKey: .type)
        switch self {
        case .application(let bundleID, let lastKnownURL):
            try c.encode(bundleID, forKey: .bundleID)
            try c.encodeIfPresent(lastKnownURL, forKey: .lastKnownURL)
        case .file(let bookmark, let path), .folder(let bookmark, let path):
            try c.encode(bookmark, forKey: .bookmark)
            try c.encode(path, forKey: .lastKnownPath)
        case .url(let url):
            try c.encode(url, forKey: .url)
        case .integration(let id, let version, let config):
            try c.encode(id, forKey: .integrationID)
            try c.encode(version, forKey: .configVersion)
            try c.encode(config, forKey: .config)
        }
    }
}

public struct WorkspaceResource: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public let workspaceID: UUID
    public var groupID: UUID?

    public var displayName: String
    public var target: ResourceTarget
    /// RS-013; applies to files and folders only.
    public var preferredApplicationBundleID: String?
    public var mode: ActivationMode
    public var note: String?
    public var sortOrder: Int

    public var createdAt: Date
    public var updatedAt: Date

    public var type: ResourceType { target.type }

    public init(
        id: UUID = UUID(),
        workspaceID: UUID,
        groupID: UUID? = nil,
        displayName: String,
        target: ResourceTarget,
        preferredApplicationBundleID: String? = nil,
        mode: ActivationMode = .required,
        note: String? = nil,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.groupID = groupID
        self.displayName = displayName
        self.target = target
        self.preferredApplicationBundleID = preferredApplicationBundleID
        self.mode = mode
        self.note = note
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }
}

public struct ResourceGroup: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public let workspaceID: UUID
    public var title: String
    public var sortOrder: Int

    public init(id: UUID = UUID(), workspaceID: UUID, title: String, sortOrder: Int = 0) {
        self.id = id
        self.workspaceID = workspaceID
        self.title = title
        self.sortOrder = sortOrder
    }
}

/// RS-007: resources are shown ungrouped first, then group by group.
/// Saving them in this order keeps activation order the same as the list.
public enum ResourceOrdering {
    public static func displayOrder(_ resources: [WorkspaceResource], groups: [ResourceGroup]) -> [WorkspaceResource] {
        let groupIDs = groups.sorted { $0.sortOrder < $1.sortOrder }.map(\.id)
        let known = Set(groupIDs)
        let ordered = resources.sorted { $0.sortOrder < $1.sortOrder }
        let ungrouped = ordered.filter { $0.groupID.map { !known.contains($0) } ?? true }
        let grouped = groupIDs.flatMap { id in ordered.filter { $0.groupID == id } }
        return ungrouped + grouped
    }
}

extension Array where Element == ResourceGroup {
    public func renumbered() -> [ResourceGroup] {
        enumerated().map { index, group in
            var copy = group
            copy.sortOrder = index
            return copy
        }
    }
}

extension Array where Element == WorkspaceResource {
    /// Returns the resources with `sortOrder` matching their array position.
    public func renumbered() -> [WorkspaceResource] {
        enumerated().map { index, resource in
            var copy = resource
            copy.sortOrder = index
            return copy
        }
    }
}

/// Whether a resource can be opened right now, and if not, why (§10.3).
public enum ResourceAvailability: Sendable, Equatable {
    case available
    case missing
    case needsRelink
    case permissionDenied
    case applicationNotInstalled
    case unsupported

    public var isAvailable: Bool { self == .available }

    public var explanation: String {
        switch self {
        case .available: "Available."
        case .missing: "The item could not be found. It may have been moved or deleted."
        case .needsRelink: "Context has lost access to this item. Select it again to relink it."
        case .permissionDenied: "Context does not have permission to open this item."
        case .applicationNotInstalled: "The application is not installed."
        case .unsupported: "Context cannot open this kind of resource."
        }
    }
}
