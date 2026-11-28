import Foundation
import Testing
@testable import ContextApplication
import ContextDomain

// MARK: Test doubles

/// Records what the fake activator did, for ordering and concurrency checks.
actor Probe {
    private(set) var activated: [UUID] = []
    private(set) var started: [UUID: Int] = [:]
    private(set) var finished: [UUID: Int] = [:]
    private(set) var maxConcurrent = 0
    private var current = 0
    private var tick = 0

    func begin(_ id: UUID) {
        tick += 1
        started[id] = tick
        activated.append(id)
        current += 1
        maxConcurrent = max(maxConcurrent, current)
    }

    func end(_ id: UUID) {
        tick += 1
        finished[id] = tick
        current -= 1
    }
}

/// A signal a test can await and release.
actor Signal {
    private var isSet = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func set() {
        isSet = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }

    func wait() async {
        if isSet { return }
        await withCheckedContinuation { waiters.append($0) }
    }
}

struct FakeActivator: ResourceActivator {
    enum Behavior: Sendable {
        case succeed(ResourceOutcome)
        case throwExpected(ResourceActivationError)
        case throwUnexpected
    }

    let probe = Probe()
    var availability: @Sendable (WorkspaceResource) -> ResourceAvailability = { _ in .available }
    var behavior: @Sendable (WorkspaceResource) -> Behavior = { _ in .succeed(.requested) }
    var delay: Duration = .zero
    var startedSignal: Signal?

    func availability(of resource: WorkspaceResource) async -> ResourceAvailability {
        availability(resource)
    }

    func activate(_ resource: WorkspaceResource, context: ActivationContext) async throws -> ResourceActivationResult {
        let startedAt = Date()
        await probe.begin(resource.id)
        await startedSignal?.set()
        defer { Task { await probe.end(resource.id) } }
        if delay > .zero { try await Task.sleep(for: delay) }
        await probe.end(resource.id)
        switch behavior(resource) {
        case .succeed(let outcome):
            return ResourceActivationResult(resource: resource, outcome: outcome, startedAt: startedAt)
        case .throwExpected(let error):
            throw error
        case .throwUnexpected:
            throw CocoaError(.fileReadUnknown)
        }
    }
}

actor FakeHistory: ActivationHistoryRepository {
    private(set) var saved: [ActivationRecord] = []
    func saveActivation(_ record: ActivationRecord) { saved.append(record) }
    func latestActivation(workspaceID: UUID) -> ActivationRecord? { saved.last }
    func activations(workspaceID: UUID, limit: Int) -> [ActivationRecord] { Array(saved.suffix(limit)) }
}

// MARK: Helpers

let workspace = Workspace(name: "Graph Coloring Paper")

func urlResource(_ name: String, order: Int, mode: ActivationMode = .required) -> WorkspaceResource {
    WorkspaceResource(
        workspaceID: workspace.id, displayName: name,
        target: .url(URL(string: "https://example.com/\(name)")!), mode: mode, sortOrder: order
    )
}

func appResource(_ bundleID: String, order: Int) -> WorkspaceResource {
    WorkspaceResource(
        workspaceID: workspace.id, displayName: bundleID,
        target: .application(bundleID: bundleID, lastKnownURL: nil), sortOrder: order
    )
}

func fileResource(_ name: String, order: Int, preferredApp: String? = nil) -> WorkspaceResource {
    WorkspaceResource(
        workspaceID: workspace.id, displayName: name,
        target: .file(bookmark: Data(), lastKnownPath: "/tmp/\(name)"),
        preferredApplicationBundleID: preferredApp, sortOrder: order
    )
}

func plan(_ resources: [WorkspaceResource], policy: ActivationPolicy = .default) -> ActivationPlan {
    ActivationPlan(workspace: workspace, resources: resources, policy: policy)
}

// MARK: Plan

@Suite("Activation plan")
struct ActivationPlanTests {
    @Test func ordersBySortOrder() {
        let resources = [urlResource("c", order: 2), urlResource("a", order: 0), urlResource("b", order: 1)]
        #expect(plan(resources).steps.map(\.resource.displayName) == ["a", "b", "c"])
    }

    @Test func manualResourcesAreSkipped() {
        let steps = plan([urlResource("m", order: 0, mode: .manual)]).steps
        #expect(steps.first?.action == .skip(reason: "Set to open manually."))
    }

    @Test(arguments: [
        (ActivationPolicy.OptionalResources.open, ActivationPlan.Step.Action.open),
        (.ask, .confirm),
    ])
    func optionalResourcesFollowPolicy(_ policy: ActivationPolicy.OptionalResources, _ expected: ActivationPlan.Step.Action) {
        let steps = plan([urlResource("o", order: 0, mode: .optional)], policy: .init(optionalResources: policy)).steps
        #expect(steps.first?.action == expected)
    }

    @Test func skipPolicySkipsOptionalResources() {
        let steps = plan([urlResource("o", order: 0, mode: .optional)], policy: .init(optionalResources: .skip)).steps
        guard case .skip = steps.first?.action else {
            Issue.record("Expected a skipped step")
            return
        }
    }

    @Test func confirmationOpensOnlySelectedSteps() {
        let a = urlResource("a", order: 0, mode: .optional)
        let b = urlResource("b", order: 1, mode: .optional)
        var activation = plan([a, b], policy: .init(optionalResources: .ask))
        #expect(activation.needsConfirmation)

        activation.confirm(including: [a.id])
        #expect(!activation.needsConfirmation)
        #expect(activation.steps[0].action == .open)
        #expect(activation.steps[1].action == .skip(reason: "Not selected when the workspace was activated."))
    }

    @Test func fileDependsOnEarlierPreferredApplication() {
        let app = appResource("com.example.Editor", order: 0)
        let file = fileResource("paper.tex", order: 1, preferredApp: "com.example.editor")
        let steps = plan([app, file]).steps
        #expect(steps[1].dependsOn == app.id)
    }

    @Test func noDependencyOnLaterApplication() {
        let file = fileResource("paper.tex", order: 0, preferredApp: "com.example.Editor")
        let app = appResource("com.example.Editor", order: 1)
        #expect(plan([file, app]).steps[0].dependsOn == nil)
    }
}

// MARK: Engine

@Suite("Activation engine")
struct ActivationEngineTests {
    @Test func opensEverythingInOrderAndSavesHistory() async throws {
        let resources = (0..<3).map { urlResource("r\($0)", order: $0) }
        let activator = FakeActivator()
        let history = FakeHistory()
        let engine = ActivationEngine(activator: activator, history: history)

        let record = try await engine.run(plan(resources))

        #expect(record.status == .completed)
        #expect(record.results.map(\.resourceID) == resources.map(\.id))
        #expect(record.results.allSatisfy { $0.outcome == .requested })
        #expect(await history.saved.map(\.id) == [record.id])
    }

    @Test func unavailableResourceDoesNotAbortActivation() async throws {
        let resources = (0..<3).map { urlResource("r\($0)", order: $0) }
        let missing = resources[1].id
        var activator = FakeActivator()
        activator.availability = { $0.id == missing ? .missing : .available }

        let record = try await ActivationEngine(activator: activator).run(plan(resources))

        #expect(record.status == .completedWithIssues)
        #expect(record.results.map(\.outcome) == [.requested, .unavailable, .requested])
        #expect(record.results[1].message == ResourceAvailability.missing.explanation)
        #expect(await activator.probe.activated == [resources[0].id, resources[2].id])
    }

    @Test func distinguishesUnsupportedFromUnexpectedFailures() async throws {
        let resources = (0..<2).map { urlResource("r\($0)", order: $0) }
        var activator = FakeActivator()
        let first = resources[0].id
        activator.behavior = {
            $0.id == first ? .throwExpected(.unsupported("Not possible.")) : .throwUnexpected
        }

        let record = try await ActivationEngine(activator: activator).run(plan(resources))

        #expect(record.results.map(\.outcome) == [.unsupported, .failed])
        #expect(record.results[0].message == "Not possible.")
        #expect(record.results[1].message?.isEmpty == false)
    }

    @Test func skippedStepsAreReportedAndNotActivated() async throws {
        let manual = urlResource("manual", order: 0, mode: .manual)
        let optional = urlResource("optional", order: 1, mode: .optional)
        let required = urlResource("required", order: 2)
        let activator = FakeActivator()

        let record = try await ActivationEngine(activator: activator)
            .run(plan([manual, optional, required], policy: .init(optionalResources: .skip)))

        #expect(record.status == .completed)
        #expect(record.results.map(\.outcome) == [.skipped, .skipped, .requested])
        #expect(await activator.probe.activated == [required.id])
    }

    @Test func refusesUnconfirmedPlan() async {
        let activation = plan([urlResource("o", order: 0, mode: .optional)], policy: .init(optionalResources: .ask))
        await #expect(throws: ActivationEngineError.unconfirmedPlan) {
            try await ActivationEngine(activator: FakeActivator()).run(activation)
        }
    }

    @Test func respectsConcurrencyLimit() async throws {
        let resources = (0..<8).map { urlResource("r\($0)", order: $0) }
        var activator = FakeActivator()
        activator.delay = .milliseconds(20)

        let record = try await ActivationEngine(activator: activator)
            .run(plan(resources, policy: .init(maxConcurrentOperations: 2)))

        #expect(record.results.count == 8)
        let maxConcurrent = await activator.probe.maxConcurrent
        #expect(maxConcurrent <= 2)
        #expect(maxConcurrent >= 1)
    }

    @Test func fileWaitsForItsPreferredApplication() async throws {
        let app = appResource("com.example.Editor", order: 0)
        let file = fileResource("paper.tex", order: 1, preferredApp: "com.example.Editor")
        var activator = FakeActivator()
        activator.delay = .milliseconds(30)

        _ = try await ActivationEngine(activator: activator)
            .run(plan([app, file], policy: .init(maxConcurrentOperations: 4)))

        let appFinished = try #require(await activator.probe.finished[app.id])
        let fileStarted = try #require(await activator.probe.started[file.id])
        #expect(fileStarted > appFinished)
    }

    @Test func preventsDuplicateActivation() async throws {
        let signal = Signal()
        var activator = FakeActivator()
        activator.delay = .milliseconds(200)
        activator.startedSignal = signal
        let engine = ActivationEngine(activator: activator)
        let activation = plan([urlResource("slow", order: 0)])

        let first = Task { try await engine.run(activation) }
        await signal.wait()
        #expect(await engine.isActivating(workspaceID: workspace.id))
        await #expect(throws: ActivationEngineError.alreadyActivating(workspaceName: workspace.name)) {
            try await engine.run(activation)
        }

        #expect(try await first.value.status == .completed)
        #expect(await !engine.isActivating(workspaceID: workspace.id))
    }

    @Test func cancellationSkipsRemainingResources() async throws {
        let signal = Signal()
        var activator = FakeActivator()
        activator.delay = .seconds(5)
        activator.startedSignal = signal
        let resources = (0..<3).map { urlResource("r\($0)", order: $0) }
        let engine = ActivationEngine(activator: activator)

        let task = Task { try await engine.run(plan(resources, policy: .init(maxConcurrentOperations: 1))) }
        await signal.wait()
        task.cancel()
        let record = try await task.value

        #expect(record.status == .cancelled)
        #expect(record.results.map(\.outcome) == [.skipped, .skipped, .skipped])
        #expect(await activator.probe.activated == [resources[0].id])
    }

    @Test func reportsProgressEvents() async throws {
        actor Events {
            var started: [UUID] = []
            var finished: [UUID] = []
            func add(_ event: ActivationEvent) {
                switch event {
                case .started(let id): started.append(id)
                case .finished(let result): finished.append(result.resourceID)
                }
            }
        }
        let events = Events()
        let resources = [urlResource("a", order: 0), urlResource("m", order: 1, mode: .manual)]

        _ = try await ActivationEngine(activator: FakeActivator()).run(plan(resources)) { await events.add($0) }

        #expect(await events.started == [resources[0].id])
        #expect(Set(await events.finished) == Set(resources.map(\.id)))
    }

    @Test func emptyWorkspaceCompletes() async throws {
        let record = try await ActivationEngine(activator: FakeActivator()).run(plan([]))
        #expect(record.status == .completed)
        #expect(record.results.isEmpty)
    }
}

@Suite("Workspace service")
struct WorkspaceServiceTests {
    @Test func copyNameStaysWithinLimit() {
        let long = String(repeating: "x", count: Workspace.maxNameLength)
        #expect(WorkspaceService.copyName(for: long).count == Workspace.maxNameLength)
        #expect(WorkspaceService.copyName(for: "Paper") == "Paper copy")
    }
}
