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

public struct SnapshotResourceState: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var resourceID: UUID?

    public var displayName: String
    public var target: ResourceTarget
    public var mode: ActivationMode
    public var order: Int

    public var windowMetadata: WindowMetadata?

    public init(
        id: UUID = UUID(),
        resourceID: UUID?,
        displayName: String,
        target: ResourceTarget,
        mode: ActivationMode,
        order: Int,
        windowMetadata: WindowMetadata? = nil
    ) {
        self.id = id
        self.resourceID = resourceID
        self.displayName = displayName
        self.target = target
        self.mode = mode
        self.order = order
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
