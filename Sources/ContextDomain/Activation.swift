import Foundation

public enum ActivationStatus: String, Codable, Sendable {
    case running
    /// Every attempted resource was confirmed or requested.
    case completed
    /// At least one resource was unavailable, unsupported, or failed.
    case completedWithIssues
    case cancelled
}

/// Per-resource outcome (§9.6). `requested` and `confirmed` are kept
/// separate so Context never claims more than it observed (§10.4).
public enum ResourceOutcome: String, Codable, Sendable, CaseIterable {
    /// Context observed the result, for example the application is running.
    case confirmed
    /// macOS accepted the request; the result could not be confirmed.
    case requested
    /// Not attempted: manual mode, policy, user choice, or cancellation.
    case skipped
    /// Missing file, application not installed, or permission revoked.
    case unavailable
    /// The operation is not possible for this resource or application.
    case unsupported
    /// Unexpected error.
    case failed

    public var isSuccess: Bool { self == .confirmed || self == .requested }
    public var isProblem: Bool { self == .unavailable || self == .unsupported || self == .failed }
}

public struct ResourceActivationResult: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var resourceID: UUID
    /// Kept so reports stay readable after the resource is renamed or removed.
    public var displayName: String

    public var outcome: ResourceOutcome
    /// Window placement, reported separately from opening.
    public var windowOutcome: ResourceOutcome?
    /// Actionable explanation for the user.
    public var message: String?

    public var startedAt: Date
    public var completedAt: Date?

    public init(
        id: UUID = UUID(),
        resourceID: UUID,
        displayName: String,
        outcome: ResourceOutcome,
        windowOutcome: ResourceOutcome? = nil,
        message: String? = nil,
        startedAt: Date,
        completedAt: Date? = Date()
    ) {
        self.id = id
        self.resourceID = resourceID
        self.displayName = displayName
        self.outcome = outcome
        self.windowOutcome = windowOutcome
        self.message = message
        self.startedAt = startedAt
        self.completedAt = completedAt
    }

    public init(
        resource: WorkspaceResource,
        outcome: ResourceOutcome,
        message: String? = nil,
        startedAt: Date,
        completedAt: Date? = Date()
    ) {
        self.init(
            resourceID: resource.id,
            displayName: resource.displayName,
            outcome: outcome,
            message: message,
            startedAt: startedAt,
            completedAt: completedAt
        )
    }
}

public struct ActivationRecord: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public let workspaceID: UUID

    public var startedAt: Date
    public var completedAt: Date?
    public var status: ActivationStatus

    public var results: [ResourceActivationResult]

    public init(
        id: UUID = UUID(),
        workspaceID: UUID,
        startedAt: Date,
        completedAt: Date?,
        status: ActivationStatus,
        results: [ResourceActivationResult]
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.status = status
        self.results = results
    }

    /// Resources a retry could help: those that failed or were unavailable.
    public var retryableResourceIDs: [UUID] {
        results.filter { $0.outcome == .failed || $0.outcome == .unavailable }.map(\.resourceID)
    }

    /// AC-014: replaces the results of retried resources and recomputes the
    /// status. A cancelled activation stays marked as cancelled.
    public func merging(retried: [ResourceActivationResult], completedAt: Date = Date()) -> ActivationRecord {
        let latest = Dictionary(retried.map { ($0.resourceID, $0) }, uniquingKeysWith: { _, last in last })
        var copy = self
        copy.results = results.map { latest[$0.resourceID] ?? $0 }
        copy.completedAt = completedAt
        if status != .cancelled {
            copy.status = copy.results.contains(where: \.outcome.isProblem) ? .completedWithIssues : .completed
        }
        return copy
    }

    public var openedCount: Int { results.filter(\.outcome.isSuccess).count }
    public var problemCount: Int { results.filter(\.outcome.isProblem).count }
    public var skippedCount: Int { results.filter { $0.outcome == .skipped }.count }
}

/// The small set of user-facing activation policies (§10.2).
public struct ActivationPolicy: Codable, Sendable, Hashable {
    public enum OptionalResources: String, Codable, Sendable, CaseIterable {
        case open
        case ask
        case skip
    }

    public var optionalResources: OptionalResources
    /// Bounded concurrency (§8.4).
    public var maxConcurrentOperations: Int

    public init(optionalResources: OptionalResources = .open, maxConcurrentOperations: Int = 3) {
        self.optionalResources = optionalResources
        self.maxConcurrentOperations = max(1, maxConcurrentOperations)
    }

    public static let `default` = ActivationPolicy()
}
