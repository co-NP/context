import Foundation
import ContextDomain

public struct ActivationContext: Sendable {
    public let workspaceID: UUID
    public let policy: ActivationPolicy
    /// Applications already running when activation began.
    public let runningApplicationBundleIDs: Set<String>
    public let startedAt: Date

    public init(workspaceID: UUID, policy: ActivationPolicy, runningApplicationBundleIDs: Set<String>, startedAt: Date) {
        self.workspaceID = workspaceID
        self.policy = policy
        self.runningApplicationBundleIDs = runningApplicationBundleIDs
        self.startedAt = startedAt
    }
}

/// Opens one kind of resource (§10.3).
public protocol ResourceActivator: Sendable {
    func availability(of resource: WorkspaceResource) async -> ResourceAvailability

    func activate(
        _ resource: WorkspaceResource,
        context: ActivationContext
    ) async throws -> ResourceActivationResult
}

/// Thrown by activators for expected, explainable failures. Any other error
/// is reported as an unexpected failure (§10.4).
public struct ResourceActivationError: Error, Sendable, LocalizedError {
    public let outcome: ResourceOutcome
    public let message: String

    public init(outcome: ResourceOutcome, message: String) {
        self.outcome = outcome
        self.message = message
    }

    public static func unavailable(_ availability: ResourceAvailability) -> Self {
        Self(outcome: availability == .unsupported ? .unsupported : .unavailable, message: availability.explanation)
    }

    public static func unsupported(_ message: String) -> Self {
        Self(outcome: .unsupported, message: message)
    }

    public var errorDescription: String? { message }
}

/// Dispatches to the activator registered for each resource type.
public struct ActivatorRegistry: ResourceActivator {
    private let activators: [ResourceType: any ResourceActivator]

    public init(_ activators: [ResourceType: any ResourceActivator]) {
        self.activators = activators
    }

    public func availability(of resource: WorkspaceResource) async -> ResourceAvailability {
        await activators[resource.type]?.availability(of: resource) ?? .unsupported
    }

    public func activate(_ resource: WorkspaceResource, context: ActivationContext) async throws -> ResourceActivationResult {
        guard let activator = activators[resource.type] else {
            throw ResourceActivationError.unsupported("Context cannot open \(resource.type.rawValue) resources yet.")
        }
        return try await activator.activate(resource, context: context)
    }
}
