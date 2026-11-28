import Foundation

/// A named working environment for a project or activity (§9.1).
public struct Workspace: Identifiable, Codable, Sendable, Hashable {
    public static let defaultIcon = "square.stack.3d.up"
    public static let maxNameLength = 120

    public let id: UUID
    public var name: String
    public var description: String
    public var icon: String
    public var accentColor: String?
    public var category: String?

    public var isPinned: Bool
    public var isArchived: Bool
    public var sortOrder: Int

    public var createdAt: Date
    public var updatedAt: Date
    public var lastActivatedAt: Date?

    public init(
        id: UUID = UUID(),
        name: String,
        description: String = "",
        icon: String = Workspace.defaultIcon,
        accentColor: String? = nil,
        category: String? = nil,
        isPinned: Bool = false,
        isArchived: Bool = false,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date? = nil,
        lastActivatedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.icon = icon
        self.accentColor = accentColor
        self.category = category
        self.isPinned = isPinned
        self.isArchived = isArchived
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.lastActivatedAt = lastActivatedAt
    }

    /// Returns a normalized copy (trimmed text, empty optionals removed),
    /// or throws if the workspace is invalid.
    public func validated() throws -> Workspace {
        var copy = self
        copy.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.description = description.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.category = category?.trimmingCharacters(in: .whitespacesAndNewlines)
        if copy.category?.isEmpty == true { copy.category = nil }
        if copy.accentColor?.isEmpty == true { copy.accentColor = nil }
        if copy.icon.trimmingCharacters(in: .whitespaces).isEmpty { copy.icon = Self.defaultIcon }

        guard !copy.name.isEmpty else { throw ValidationError.emptyName }
        guard copy.name.count <= Self.maxNameLength else {
            throw ValidationError.nameTooLong(max: Self.maxNameLength)
        }
        if let color = copy.accentColor, !HexColor.isValid(color) {
            throw ValidationError.invalidAccentColor(color)
        }
        return copy
    }

    /// Search over name, description, and category (WS-010).
    public func matches(search query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        return name.localizedStandardContains(query)
            || description.localizedStandardContains(query)
            || (category?.localizedStandardContains(query) ?? false)
    }
}
