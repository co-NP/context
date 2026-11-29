import Foundation
import os
import ContextDomain

public enum ActivationEvent: Sendable {
    case started(resourceID: UUID)
    case finished(ResourceActivationResult)
}

public enum ActivationEngineError: Error, Equatable, Sendable, LocalizedError {
    case alreadyActivating(workspaceName: String)
    case unconfirmedPlan

    public var errorDescription: String? {
        switch self {
        case .alreadyActivating(let name): "“\(name)” is already being activated."
        case .unconfirmedPlan: "Choose which optional resources to open before activating."
        }
    }
}

/// Runs activation plans (§10). Independent of the UI and testable with
/// fake activators.
///
/// - One failed resource never stops the others.
/// - At most `policy.maxConcurrentOperations` resources open at once, and
///   they are started in plan order.
/// - A step with a dependency waits for that earlier step to finish.
/// - Cancelling the calling task skips steps that have not started.
/// - The same workspace cannot be activated twice at once (AC-012).
public actor ActivationEngine {
    public typealias RunningApplications = @Sendable () async -> Set<String>

    private let activator: any ResourceActivator
    private let history: (any ActivationHistoryRepository)?
    private let windows: (any WindowLayoutService)?
    private let runningApplications: RunningApplications
    private var activeWorkspaces: Set<UUID> = []
    private let logger = Logger(subsystem: "Context", category: "Activation")

    public init(
        activator: any ResourceActivator,
        history: (any ActivationHistoryRepository)? = nil,
        windows: (any WindowLayoutService)? = nil,
        runningApplications: @escaping RunningApplications = { [] }
    ) {
        self.activator = activator
        self.history = history
        self.windows = windows
        self.runningApplications = runningApplications
    }

    public func isActivating(workspaceID: UUID) -> Bool {
        activeWorkspaces.contains(workspaceID)
    }

    /// Runs the plan. With `persist` false the record is returned but not
    /// saved, for retries that are merged into an earlier record.
    @discardableResult
    public func run(
        _ plan: ActivationPlan,
        persist: Bool = true,
        onEvent: @escaping @Sendable (ActivationEvent) async -> Void = { _ in }
    ) async throws -> ActivationRecord {
        guard !plan.needsConfirmation else { throw ActivationEngineError.unconfirmedPlan }
        let workspaceID = plan.workspace.id
        guard activeWorkspaces.insert(workspaceID).inserted else {
            throw ActivationEngineError.alreadyActivating(workspaceName: plan.workspace.name)
        }
        defer { activeWorkspaces.remove(workspaceID) }

        let startedAt = Date()
        let context = ActivationContext(
            workspaceID: workspaceID,
            policy: plan.policy,
            runningApplicationBundleIDs: await runningApplications(),
            startedAt: startedAt
        )
        let results = await Self.execute(
            plan.steps, activator: activator, context: context,
            windows: plan.windowLayouts.isEmpty ? nil : windows.map { ($0, plan.windowLayouts) },
            onEvent: onEvent
        )
        let record = ActivationRecord(
            workspaceID: workspaceID,
            startedAt: startedAt,
            completedAt: Date(),
            status: Self.status(for: results, cancelled: Task.isCancelled),
            results: results
        )

        if persist, let history {
            do {
                try await history.saveActivation(record)
            } catch {
                logger.error("Could not save activation record: \(error.localizedDescription, privacy: .public)")
            }
        }
        return record
    }

    static func status(for results: [ResourceActivationResult], cancelled: Bool) -> ActivationStatus {
        if cancelled { return .cancelled }
        return results.contains { $0.outcome.isProblem } ? .completedWithIssues : .completed
    }

    private static let cancelledMessage = "Activation was cancelled before this item opened."

    private static func execute(
        _ steps: [ActivationPlan.Step],
        activator: any ResourceActivator,
        context: ActivationContext,
        windows: (service: any WindowLayoutService, layouts: [String: WindowMetadata])?,
        onEvent: @escaping @Sendable (ActivationEvent) async -> Void
    ) async -> [ResourceActivationResult] {
        let semaphore = AsyncSemaphore(limit: context.policy.maxConcurrentOperations)
        let gates = Dictionary(uniqueKeysWithValues: steps.map { ($0.id, CompletionGate()) })

        let collected = await withTaskGroup(
            of: ResourceActivationResult.self,
            returning: [UUID: ResourceActivationResult].self
        ) { group in
            var collected: [UUID: ResourceActivationResult] = [:]

            for step in steps {
                guard let gate = gates[step.id] else { continue }

                var skipReason: String?
                if case .skip(let reason) = step.action { skipReason = reason }
                if skipReason == nil, Task.isCancelled { skipReason = cancelledMessage }
                if let skipReason {
                    let result = ResourceActivationResult(
                        resource: step.resource, outcome: .skipped, message: skipReason, startedAt: Date()
                    )
                    collected[step.id] = result
                    await gate.open()
                    await onEvent(.finished(result))
                    continue
                }

                // Acquire in plan order so resources start in sortOrder.
                await semaphore.acquire()
                let dependency = step.dependsOn.flatMap { gates[$0] }
                group.addTask {
                    if let dependency { await dependency.wait() }
                    var result = await perform(step.resource, activator: activator, context: context, onEvent: onEvent)
                    if let windows, result.outcome.isSuccess,
                       case .application(let bundleID, _) = step.resource.target,
                       let metadata = windows.layouts[bundleID.lowercased()] {
                        let placement = await windows.service.restore(metadata)
                        result.windowOutcome = placement.outcome
                        result.message = [result.message, placement.message].compactMap { $0 }.joined(separator: " ")
                    }
                    await semaphore.release()
                    await gate.open()
                    await onEvent(.finished(result))
                    return result
                }
            }

            for await result in group {
                collected[result.resourceID] = result
            }
            return collected
        }
        return steps.compactMap { collected[$0.id] }
    }

    private static func perform(
        _ resource: WorkspaceResource,
        activator: any ResourceActivator,
        context: ActivationContext,
        onEvent: @Sendable (ActivationEvent) async -> Void
    ) async -> ResourceActivationResult {
        let startedAt = Date()
        if Task.isCancelled {
            return ResourceActivationResult(resource: resource, outcome: .skipped, message: cancelledMessage, startedAt: startedAt)
        }
        await onEvent(.started(resourceID: resource.id))

        let availability = await activator.availability(of: resource)
        guard availability.isAvailable else {
            let error = ResourceActivationError.unavailable(availability)
            return ResourceActivationResult(resource: resource, outcome: error.outcome, message: error.message, startedAt: startedAt)
        }

        do {
            return try await activator.activate(resource, context: context)
        } catch let error as ResourceActivationError {
            return ResourceActivationResult(resource: resource, outcome: error.outcome, message: error.message, startedAt: startedAt)
        } catch is CancellationError {
            return ResourceActivationResult(resource: resource, outcome: .skipped, message: cancelledMessage, startedAt: startedAt)
        } catch {
            return ResourceActivationResult(resource: resource, outcome: .failed, message: error.localizedDescription, startedAt: startedAt)
        }
    }
}

/// FIFO counting semaphore for bounded concurrency.
actor AsyncSemaphore {
    private var available: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) {
        available = max(1, limit)
    }

    func acquire() async {
        if available > 0 {
            available -= 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty {
            available += 1
        } else {
            waiters.removeFirst().resume()
        }
    }
}

/// One-shot signal: `wait()` returns once `open()` has been called.
actor CompletionGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func open() {
        isOpen = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }
}
