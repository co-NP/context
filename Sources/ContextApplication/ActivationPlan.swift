import Foundation
import ContextDomain

/// What an activation will do, built before anything is opened so it can
/// be shown and confirmed (§10.1).
public struct ActivationPlan: Sendable {
    public struct Step: Sendable, Identifiable, Hashable {
        public enum Action: Sendable, Hashable {
            case open
            case skip(reason: String)
            /// Optional resource waiting for the user's choice (policy `ask`).
            case confirm
        }

        public var id: UUID { resource.id }
        public let resource: WorkspaceResource
        public var action: Action
        /// An earlier application step this step waits for (§8.4).
        public var dependsOn: UUID?
    }

    public let workspace: Workspace
    public let policy: ActivationPolicy
    public private(set) var steps: [Step]
    /// AC-010: window positions to restore after applications open, keyed by
    /// lowercased bundle identifier. Empty means no window restoration.
    public var windowLayouts: [String: WindowMetadata] = [:]

    public init(workspace: Workspace, resources: [WorkspaceResource], policy: ActivationPolicy) {
        self.workspace = workspace
        self.policy = policy

        var applicationSteps: [String: UUID] = [:]
        var steps: [Step] = []
        for resource in resources.sorted(by: { $0.sortOrder < $1.sortOrder }) {
            let action: Step.Action
            switch resource.mode {
            case .required:
                action = .open
            case .manual:
                action = .skip(reason: "Set to open manually.")
            case .optional:
                switch policy.optionalResources {
                case .open: action = .open
                case .ask: action = .confirm
                case .skip: action = .skip(reason: "Optional resources are skipped by your activation settings.")
                }
            }

            // Only earlier steps can be dependencies. This keeps ordering
            // simple and rules out deadlock under bounded concurrency.
            let dependency = resource.preferredApplicationBundleID.flatMap { applicationSteps[$0.lowercased()] }
            steps.append(Step(resource: resource, action: action, dependsOn: dependency))

            // A skipped application step finishes at once, so depending on it is harmless.
            if case .application(let bundleID, _) = resource.target {
                applicationSteps[bundleID.lowercased()] = applicationSteps[bundleID.lowercased()] ?? resource.id
            }
        }
        self.steps = steps
    }

    public var needsConfirmation: Bool { steps.contains { $0.action == .confirm } }

    /// Resolves `confirm` steps: the given IDs open, the rest are skipped.
    public mutating func confirm(including ids: Set<UUID>) {
        for index in steps.indices where steps[index].action == .confirm {
            steps[index].action = ids.contains(steps[index].id)
                ? .open
                : .skip(reason: "Not selected when the workspace was activated.")
        }
    }

    public var openCount: Int { steps.filter { $0.action == .open }.count }
}
