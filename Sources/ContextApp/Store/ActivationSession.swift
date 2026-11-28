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

    let id = UUID()
    private(set) var plan: ActivationPlan
    var phase: Phase = .preparing
    private(set) var states: [UUID: StepState] = [:]
    /// Optional resources the user has chosen to open (policy `ask`).
    var includedOptionalIDs: Set<UUID>
    @ObservationIgnored var task: Task<Void, Never>?

    init(plan: ActivationPlan) {
        self.plan = plan
        includedOptionalIDs = Set(plan.steps.filter { $0.action == .confirm }.map(\.id))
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
