import CoreGraphics
import Foundation
import Testing
@testable import ContextApplication
@testable import ContextInfrastructure
import ContextDomain

/// Records requests and answers with fixed results; no real windows.
actor FakeWindowService: WindowLayoutService {
    var available = true
    var layout: [String: WindowMetadata] = [:]
    private(set) var restored: [String] = []

    init(available: Bool = true, layout: [String: WindowMetadata] = [:]) {
        self.available = available
        self.layout = layout
    }

    func isAvailable() -> Bool { available }

    func captureLayout(bundleIDs: [String]) -> [String: WindowMetadata] {
        layout.filter { key, _ in bundleIDs.map { $0.lowercased() }.contains(key) }
    }

    func restore(_ metadata: WindowMetadata) -> (outcome: ResourceOutcome, message: String) {
        restored.append(metadata.applicationBundleID)
        return (.confirmed, "Window restored.")
    }
}

/// Succeeds for every resource without opening anything.
struct SucceedingActivator: ResourceActivator {
    func availability(of resource: WorkspaceResource) async -> ResourceAvailability { .available }
    func activate(_ resource: WorkspaceResource, context: ActivationContext) async throws -> ResourceActivationResult {
        ResourceActivationResult(resource: resource, outcome: .confirmed, message: "Launched.", startedAt: Date())
    }
}

private let frame = WindowFrame(x: 10, y: 20, width: 800, height: 600)

@Suite("Retry")
struct RetryTests {
    private func record(_ outcomes: [ResourceOutcome], status: ActivationStatus = .completedWithIssues) -> ActivationRecord {
        ActivationRecord(
            workspaceID: UUID(), startedAt: Date(), completedAt: Date(), status: status,
            results: outcomes.map { ResourceActivationResult(resourceID: UUID(), displayName: "x", outcome: $0, startedAt: Date()) }
        )
    }

    @Test func retryableResourcesAreFailedOrUnavailable() {
        let original = record([.confirmed, .failed, .unavailable, .unsupported, .skipped])
        #expect(original.retryableResourceIDs == [original.results[1].resourceID, original.results[2].resourceID])
    }

    @Test func mergingReplacesResultsAndRecomputesStatus() {
        let original = record([.confirmed, .failed])
        let fixed = ResourceActivationResult(resourceID: original.results[1].resourceID, displayName: "x", outcome: .requested, startedAt: Date())
        let merged = original.merging(retried: [fixed])

        #expect(merged.id == original.id)
        #expect(merged.results.map(\.outcome) == [.confirmed, .requested])
        #expect(merged.status == .completed)

        let stillFailing = ResourceActivationResult(resourceID: original.results[1].resourceID, displayName: "x", outcome: .failed, startedAt: Date())
        #expect(original.merging(retried: [stillFailing]).status == .completedWithIssues)
    }

    @Test func cancelledRecordsStayCancelled() {
        let original = record([.failed], status: .cancelled)
        let fixed = ResourceActivationResult(resourceID: original.results[0].resourceID, displayName: "x", outcome: .requested, startedAt: Date())
        #expect(original.merging(retried: [fixed]).status == .cancelled)
    }

    @Test func runWithoutPersistDoesNotSaveAndMergedRecordReplacesOriginal() async throws {
        let store = try SQLiteStore.inMemory()
        let workspace = try await WorkspaceService(repository: store).createWorkspace(Workspace(name: "W"))
        let resource = WorkspaceResource(workspaceID: workspace.id, displayName: "Page", target: .url(URL(string: "https://example.com")!))
        let engine = ActivationEngine(activator: SucceedingActivator(), history: store)
        let plan = ActivationPlan(workspace: workspace, resources: [resource], policy: .default)

        let first = try await engine.run(plan)
        let retry = try await engine.run(plan, persist: false)
        #expect(try await store.activations(workspaceID: workspace.id, limit: 10).map(\.id) == [first.id])

        let merged = first.merging(retried: retry.results)
        try await store.saveActivation(merged)
        let saved = try await store.activations(workspaceID: workspace.id, limit: 10)
        #expect(saved.map(\.id) == [first.id])
        #expect(saved.first?.results.first?.id == retry.results.first?.id)
    }
}

@Suite("Window restoration")
struct WindowRestorationTests {
    @Test func engineRestoresWindowsForApplicationsWithLayouts() async throws {
        let workspace = Workspace(name: "W")
        let app = WorkspaceResource(workspaceID: workspace.id, displayName: "Editor",
                                    target: .application(bundleID: "com.example.Editor", lastKnownURL: nil), sortOrder: 0)
        let other = WorkspaceResource(workspaceID: workspace.id, displayName: "Other",
                                      target: .application(bundleID: "com.example.Other", lastKnownURL: nil), sortOrder: 1)
        let page = WorkspaceResource(workspaceID: workspace.id, displayName: "Page",
                                     target: .url(URL(string: "https://example.com")!), sortOrder: 2)
        let windows = FakeWindowService()
        var plan = ActivationPlan(workspace: workspace, resources: [app, other, page], policy: .default)
        plan.windowLayouts = ["com.example.editor": WindowMetadata(applicationBundleID: "com.example.Editor", frame: frame)]

        let record = try await ActivationEngine(activator: SucceedingActivator(), windows: windows).run(plan)

        #expect(record.results[0].windowOutcome == .confirmed)
        #expect(record.results[0].message == "Launched. Window restored.")
        #expect(record.results[1].windowOutcome == nil)
        #expect(record.results[2].windowOutcome == nil)
        #expect(await windows.restored == ["com.example.Editor"])
    }

    @Test func noLayoutsMeansNoWindowWork() async throws {
        let workspace = Workspace(name: "W")
        let app = WorkspaceResource(workspaceID: workspace.id, displayName: "Editor",
                                    target: .application(bundleID: "com.example.Editor", lastKnownURL: nil))
        let windows = FakeWindowService()
        let plan = ActivationPlan(workspace: workspace, resources: [app], policy: .default)
        let record = try await ActivationEngine(activator: SucceedingActivator(), windows: windows).run(plan)
        #expect(record.results[0].windowOutcome == nil)
        #expect(await windows.restored.isEmpty)
    }

    @Test func snapshotsIncludeWindowPositionsOnlyWhenAskedAndAvailable() async throws {
        let store = try SQLiteStore.inMemory()
        let workspaces = WorkspaceService(repository: store)
        let workspace = try await workspaces.createWorkspace(Workspace(name: "W"))
        try await workspaces.replaceResources(sampleResources(for: workspace), workspaceID: workspace.id)
        let layout = ["com.apple.safari": WindowMetadata(applicationBundleID: "com.apple.Safari", frame: frame)]

        let service = SnapshotService(workspaces: store, snapshots: store, windows: FakeWindowService(layout: layout))
        let plain = try await service.capture(workspaceID: workspace.id, name: "Plain")
        let withWindows = try await service.capture(workspaceID: workspace.id, name: "Windows", includeWindows: true)
        #expect(plain.windowLayouts.isEmpty)
        #expect(withWindows.windowLayouts["com.apple.safari"]?.frame == frame)
        #expect(try await service.latestWindowLayouts(workspaceID: workspace.id)["com.apple.safari"] != nil)

        let unavailable = SnapshotService(workspaces: store, snapshots: store, windows: FakeWindowService(available: false, layout: layout))
        #expect(try await unavailable.capture(workspaceID: workspace.id, name: "Off", includeWindows: true).windowLayouts.isEmpty)
    }

    @Test func framesMatchWithinTolerance() {
        let base = CGRect(x: 10, y: 20, width: 800, height: 600)
        #expect(AccessibilityWindowService.framesMatch(base, base.offsetBy(dx: 1.5, dy: -1)))
        #expect(!AccessibilityWindowService.framesMatch(base, base.insetBy(dx: 5, dy: 0)))
    }

    @Test func connectedDisplaysHaveStableIdentifiers() {
        let displays = AccessibilityWindowService.connectedDisplayUUIDs()
        #expect(!displays.isEmpty)
        let main = CGDisplayBounds(CGMainDisplayID())
        if let uuid = AccessibilityWindowService.displayUUID(containing: main) {
            #expect(displays.contains(uuid))
        }
    }
}
