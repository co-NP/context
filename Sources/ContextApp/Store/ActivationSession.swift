import Observation
import Foundation
import ContextDomain
import ContextApplication

/// State of one activation, from confirmation through the final report.
@MainActor
@Observable
final class ActivationSession: Identifiable {
    enum Phase {
        case preparing
        case confirming
        case running
        case finished(ActivationRecord)
        case failed(String)
    }

    enum StepState: Equatable {
        case pending
        case running
        case done(ResourceActivationResult)
    }

    struct Row: Identifiable {
        let id: UUID
        let name: String
    }

    let id = UUID()
    private(set) var plan: ActivationPlan
    var phase: Phase = .preparing
    private(set) var states: [UUID: StepState] = [:]
    /// The resources shown while running and in the report.
    private(set) var rows: [Row]
    private(set) var isRetrying = false
    /// Optional resources the user has chosen to open (policy `ask`).
    var includedOptionalIDs: Set<UUID>
    @ObservationIgnored var task: Task<Void, Never>?

    init(plan: ActivationPlan) {
        self.plan = plan
        rows = plan.steps.map { Row(id: $0.id, name: $0.resource.displayName) }
        includedOptionalIDs = Set(plan.steps.filter { $0.action == .confirm }.map(\.id))
    }

    /// A session showing a finished report, for retrying from it.
    init(record: ActivationRecord, workspace: Workspace) {
        plan = ActivationPlan(workspace: workspace, resources: [], policy: .default)
        rows = record.results.map { Row(id: $0.resourceID, name: $0.displayName) }
        includedOptionalIDs = []
        finish(with: record)
    }

    var record: ActivationRecord? {
        if case .finished(let record) = phase { record } else { nil }
    }

    /// AC-014: marks the given rows as waiting and switches to running.
    func beginRetry(_ ids: Set<UUID>) {
        isRetrying = true
        for id in ids { states[id] = .pending }
        phase = .running
    }

    var workspace: Workspace { plan.workspace }

    var isRunning: Bool {
        if case .running = phase { true } else { false }
    }

    /// Resolves confirmation choices and returns the plan to run.
    func beginRunning() -> ActivationPlan {
        plan.confirm(including: includedOptionalIDs)
        states = Dictionary(uniqueKeysWithValues: plan.steps.map { ($0.id, .pending) })
        phase = .running
        return plan
    }

    func apply(_ event: ActivationEvent) {
        switch event {
        case .started(let id): states[id] = .running
        case .finished(let result): states[result.resourceID] = .done(result)
        }
    }

    func finish(with record: ActivationRecord) {
        for result in record.results { states[result.resourceID] = .done(result) }
        phase = .finished(record)
    }

    func fail(_ message: String) {
        phase = .failed(message)
    }

    /// AC-008.
    func cancel() {
        task?.cancel()
    }

    func state(for id: UUID) -> StepState {
        states[id] ?? .pending
    }

    var plannedOpenCount: Int {
        plan.steps.filter { $0.action == .open || ($0.action == .confirm && includedOptionalIDs.contains($0.id)) }.count
    }
}
