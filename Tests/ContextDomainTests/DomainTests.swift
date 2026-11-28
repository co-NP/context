import Foundation
import Testing
@testable import ContextDomain

@Suite("Workspace validation")
struct WorkspaceValidationTests {
    @Test func trimsAndNormalizes() throws {
        let workspace = try Workspace(
            name: "  Graph Coloring Paper \n",
            description: "  notes ",
            icon: " ",
            accentColor: "",
            category: "   "
        ).validated()
        #expect(workspace.name == "Graph Coloring Paper")
        #expect(workspace.description == "notes")
        #expect(workspace.icon == Workspace.defaultIcon)
        #expect(workspace.accentColor == nil)
        #expect(workspace.category == nil)
    }

    @Test func rejectsEmptyName() {
        #expect(throws: ValidationError.emptyName) { try Workspace(name: "   ").validated() }
    }

    @Test func rejectsLongName() {
        let name = String(repeating: "a", count: Workspace.maxNameLength + 1)
        #expect(throws: ValidationError.nameTooLong(max: Workspace.maxNameLength)) {
            try Workspace(name: name).validated()
        }
    }

    @Test(arguments: ["#0A84FF", "#ffffff"])
    func acceptsHexColors(_ color: String) throws {
        #expect(try Workspace(name: "A", accentColor: color).validated().accentColor == color)
    }

    @Test(arguments: ["blue", "#12345", "#GGGGGG", "0A84FF0"])
    func rejectsInvalidColors(_ color: String) {
        #expect(throws: ValidationError.invalidAccentColor(color)) {
            try Workspace(name: "A", accentColor: color).validated()
        }
    }

    @Test func searchMatchesNameDescriptionAndCategory() {
        let workspace = Workspace(name: "Algorithms Course", description: "Lecture materials", category: "Teaching")
        #expect(workspace.matches(search: "algo"))
        #expect(workspace.matches(search: "LECTURE"))
        #expect(workspace.matches(search: "teach"))
        #expect(workspace.matches(search: "  "))
        #expect(!workspace.matches(search: "research"))
    }
}

@Suite("Web URL validation")
struct WebURLTests {
    @Test(arguments: [
        ("example.com", "https://example.com"),
        ("https://example.com/a?b=1", "https://example.com/a?b=1"),
        ("http://localhost:8080", "http://localhost:8080"),
        ("localhost:3000", "https://localhost:3000"),
        ("  scholar.google.com  ", "https://scholar.google.com"),
    ])
    func acceptsWebAddresses(_ input: String, _ expected: String) throws {
        #expect(try WebURL.parse(input).absoluteString == expected)
    }

    @Test(arguments: [
        ("javascript:alert(1)", "javascript"),
        ("mailto:someone@example.com", "mailto"),
        ("file:///etc/hosts", "file"),
        ("ftp://example.com", "ftp"),
    ])
    func rejectsOtherSchemes(_ input: String, _ scheme: String) {
        #expect(throws: ValidationError.unsupportedURLScheme(scheme)) { try WebURL.parse(input) }
    }

    @Test func rejectsEmptyAndMalformed() {
        #expect(throws: ValidationError.emptyTarget) { try WebURL.parse("  ") }
        #expect(throws: ValidationError.self) { try WebURL.parse("not a url") }
        #expect(throws: ValidationError.self) { try WebURL.validate(URL(string: "https://")!) }
    }
}

@Suite("Resource targets")
struct ResourceTargetTests {
    static let targets: [ResourceTarget] = [
        .application(bundleID: "com.apple.Safari", lastKnownURL: URL(fileURLWithPath: "/Applications/Safari.app")),
        .application(bundleID: "com.apple.TextEdit", lastKnownURL: nil),
        .file(bookmark: Data([1, 2, 3]), lastKnownPath: "/Users/me/paper.tex"),
        .folder(bookmark: Data(), lastKnownPath: "/Users/me/Literature"),
        .url(URL(string: "https://example.com")!),
        .integration(id: "browser.profile", configVersion: 2, config: Data("{}".utf8)),
    ]

    @Test(arguments: targets)
    func roundTripsThroughJSON(_ target: ResourceTarget) throws {
        let data = try JSONEncoder().encode(target)
        #expect(try JSONDecoder().decode(ResourceTarget.self, from: data) == target)
    }

    @Test func encodesAnExplicitTypeTag() throws {
        let data = try JSONEncoder().encode(ResourceTarget.url(URL(string: "https://example.com")!))
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(object?["type"] as? String == "url")
    }

    @Test func rejectsUnknownTypes() {
        let data = Data(#"{"type":"spaceship"}"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ResourceTarget.self, from: data) }
    }

    @Test func typeIsDerivedFromTarget() {
        let resource = WorkspaceResource(workspaceID: UUID(), displayName: "x", target: Self.targets[3])
        #expect(resource.type == .folder)
    }

    @Test func identityIgnoresBookmarkDataAndBundleCase() {
        #expect(
            ResourceTarget.file(bookmark: Data([1]), lastKnownPath: "/a").identityKey
                == ResourceTarget.file(bookmark: Data([2]), lastKnownPath: "/a").identityKey
        )
        #expect(
            ResourceTarget.application(bundleID: "com.apple.Safari", lastKnownURL: nil).identityKey
                == ResourceTarget.application(bundleID: "com.apple.safari", lastKnownURL: nil).identityKey
        )
    }

    @Test func renumberingMatchesPosition() {
        let id = UUID()
        let resources = [5, 9, 2].map {
            WorkspaceResource(workspaceID: id, displayName: "\($0)", target: .url(URL(string: "https://e.com")!), sortOrder: $0)
        }
        #expect(resources.renumbered().map(\.sortOrder) == [0, 1, 2])
    }
}

@Suite("Activation records")
struct ActivationRecordTests {
    @Test func countsOutcomes() {
        let outcomes: [ResourceOutcome] = [.confirmed, .requested, .skipped, .unavailable, .failed, .unsupported]
        let record = ActivationRecord(
            workspaceID: UUID(), startedAt: Date(), completedAt: Date(), status: .completedWithIssues,
            results: outcomes.map {
                ResourceActivationResult(resourceID: UUID(), displayName: "x", outcome: $0, startedAt: Date())
            }
        )
        #expect(record.openedCount == 2)
        #expect(record.skippedCount == 1)
        #expect(record.problemCount == 3)
    }

    @Test func policyClampsConcurrency() {
        #expect(ActivationPolicy(maxConcurrentOperations: 0).maxConcurrentOperations == 1)
    }
}
