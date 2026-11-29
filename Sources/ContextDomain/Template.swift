import Foundation

/// A reusable starting point for new workspaces (§21). The definition is a
/// workspace export document, so templates can also be shared as files.
public struct WorkspaceTemplate: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var name: String
    public var createdAt: Date
    public var definition: Data

    public init(id: UUID = UUID(), name: String, createdAt: Date = Date(), definition: Data) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.definition = definition
    }
}
