import Foundation
import ContextDomain

/// Links that other apps, Shortcuts, and scripts can open, for example
/// `contextapp://activate?name=Graph%20Coloring%20Paper`.
public enum URLCommand: Equatable, Sendable {
    public enum WorkspaceReference: Equatable, Sendable {
        case id(UUID)
        case name(String)
    }

    /// Bring Context forward, optionally selecting a workspace.
    case show(WorkspaceReference?)
    /// Activate a workspace.
    case activate(WorkspaceReference)
    /// Open the command palette.
    case palette

    public static let scheme = "contextapp"

    public static func parse(_ url: URL) -> URLCommand? {
        guard url.scheme?.lowercased() == scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        let action = (components.host ?? components.path).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let reference = Self.reference(in: components.queryItems ?? [])

        switch action {
        case "show", "": return .show(reference)
        case "activate": return reference.map(URLCommand.activate)
        case "palette": return .palette
        default: return nil
        }
    }

    private static func reference(in items: [URLQueryItem]) -> WorkspaceReference? {
        if let value = items.first(where: { $0.name == "id" })?.value, let id = UUID(uuidString: value) {
            return .id(id)
        }
        if let name = items.first(where: { $0.name == "name" })?.value?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
            return .name(name)
        }
        return nil
    }

    /// A link that activates the workspace, stable across renames.
    public static func activationURL(for workspaceID: UUID) -> URL {
        URL(string: "\(scheme)://activate?id=\(workspaceID.uuidString)")!
    }

    /// Finds the workspace by identifier, or by exact name ignoring case.
    public static func resolve(_ reference: WorkspaceReference, in workspaces: [Workspace]) -> Workspace? {
        switch reference {
        case .id(let id):
            return workspaces.first { $0.id == id }
        case .name(let name):
            return workspaces.first { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        }
    }
}
