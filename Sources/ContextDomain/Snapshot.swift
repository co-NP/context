import Foundation

/// A saved copy of a workspace's configured resources (§9.3, §22).
public struct WorkspaceSnapshot: Identifiable, Codable, Sendable, Hashable {
    public static let currentSchemaVersion = 1

    public let id: UUID
    public let workspaceID: UUID

    public var name: String
    public var createdAt: Date
    public var resourceStates: [SnapshotResourceState]
    public var schemaVersion: Int

    public init(
        id: UUID = UUID(),
        workspaceID: UUID,
        name: String,
        createdAt: Date = Date(),
        resourceStates: [SnapshotResourceState],
        schemaVersion: Int = WorkspaceSnapshot.currentSchemaVersion
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.name = name
        self.createdAt = createdAt
        self.resourceStates = resourceStates
        self.schemaVersion = schemaVersion
    }
}

extension WorkspaceSnapshot {
    public static let maxNameLength = 120

    /// CP-001: records the workspace's configured resources, in order.
    public static func capture(
        name: String,
        workspaceID: UUID,
        resources: [WorkspaceResource],
        at date: Date = Date()
    ) throws -> WorkspaceSnapshot {
        let states = resources
            .sorted { $0.sortOrder < $1.sortOrder }
            .enumerated()
            .map { index, resource in
                SnapshotResourceState(
                    resourceID: resource.id,
                    displayName: resource.displayName,
                    target: resource.target,
                    mode: resource.mode,
                    order: index,
                    preferredApplicationBundleID: resource.preferredApplicationBundleID,
                    note: resource.note,
                    groupID: resource.groupID
                )
            }
        return WorkspaceSnapshot(
            workspaceID: workspaceID,
            name: try validatedName(name),
            createdAt: date,
            resourceStates: states
        )
    }

    public static func validatedName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ValidationError.emptyName }
        guard trimmed.count <= maxNameLength else { throw ValidationError.nameTooLong(max: maxNameLength) }
        return trimmed
    }

    /// Window positions recorded for the snapshot's applications, keyed by
    /// lowercased bundle identifier.
    public var windowLayouts: [String: WindowMetadata] {
        var layouts: [String: WindowMetadata] = [:]
        for state in resourceStates {
            guard case .application(let bundleID, _) = state.target, let metadata = state.windowMetadata else { continue }
            layouts[bundleID.lowercased()] = metadata
        }
        return layouts
    }

    /// The resource list this snapshot describes, ready to replace the
    /// workspace's current list. Resource identifiers are kept where
    /// possible so restored items match the ones they replace.
    public func makeResources(at date: Date = Date(), existingGroupIDs: Set<UUID> = []) -> [WorkspaceResource] {
        var usedIDs: Set<UUID> = []
        return resourceStates
            .sorted { $0.order < $1.order }
            .enumerated()
            .map { index, state in
                let id = state.resourceID.flatMap { usedIDs.insert($0).inserted ? $0 : nil } ?? UUID()
                return WorkspaceResource(
                    id: id,
                    workspaceID: workspaceID,
                    groupID: state.groupID.flatMap { existingGroupIDs.contains($0) ? $0 : nil },
                    displayName: state.displayName,
                    target: state.target,
                    preferredApplicationBundleID: state.preferredApplicationBundleID,
                    mode: state.mode,
                    note: state.note,
                    sortOrder: index,
                    createdAt: date
                )
            }
    }
}

public struct SnapshotResourceState: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var resourceID: UUID?

    public var displayName: String
    public var target: ResourceTarget
    public var mode: ActivationMode
    public var order: Int
    public var preferredApplicationBundleID: String?
    public var note: String?
    /// RS-007: restored only if the group still exists.
    public var groupID: UUID?

    public var windowMetadata: WindowMetadata?

    public init(
        id: UUID = UUID(),
        resourceID: UUID?,
        displayName: String,
        target: ResourceTarget,
        mode: ActivationMode,
        order: Int,
        preferredApplicationBundleID: String? = nil,
        note: String? = nil,
        groupID: UUID? = nil,
        windowMetadata: WindowMetadata? = nil
    ) {
        self.id = id
        self.resourceID = resourceID
        self.displayName = displayName
        self.target = target
        self.mode = mode
        self.order = order
        self.preferredApplicationBundleID = preferredApplicationBundleID
        self.note = note
        self.groupID = groupID
        self.windowMetadata = windowMetadata
    }
}

/// Best-effort window placement (§9.5).
public struct WindowMetadata: Codable, Sendable, Hashable {
    public var applicationBundleID: String
    public var windowIdentifier: String?

    /// Global screen coordinates, top-left origin (the Accessibility
    /// convention). Convert explicitly when working with AppKit frames.
    public var frame: WindowFrame?
    /// Stable display UUID from CGDisplayCreateUUIDFromDisplayID.
    public var displayUUID: String?

    public var capturedAt: Date

    public init(
        applicationBundleID: String,
        windowIdentifier: String? = nil,
        frame: WindowFrame? = nil,
        displayUUID: String? = nil,
        capturedAt: Date = Date()
    ) {
        self.applicationBundleID = applicationBundleID
        self.windowIdentifier = windowIdentifier
        self.frame = frame
        self.displayUUID = displayUUID
        self.capturedAt = capturedAt
    }
}

/// A window rectangle in global screen coordinates, top-left origin.
public struct WindowFrame: Codable, Sendable, Hashable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}
