import Foundation
import UniformTypeIdentifiers
import ContextDomain

public enum ResourceFactoryError: Error, LocalizedError {
    case notAFileURL
    case missingBundleIdentifier(String)

    public var errorDescription: String? {
        switch self {
        case .notAFileURL: "Only files, folders, and applications can be added this way."
        case .missingBundleIdentifier(let name): "“\(name)” does not have a bundle identifier, so Context cannot launch it reliably."
        }
    }
}

/// Turns user-selected or dropped items into workspace resources.
public struct ResourceFactory: Sendable {
    private let bookmarks: BookmarkService

    public init(bookmarks: BookmarkService = BookmarkService()) {
        self.bookmarks = bookmarks
    }

    /// Applications become application resources (by bundle identifier);
    /// folders and files are stored as bookmarks plus their last known path.
    public func makeResource(from url: URL, workspaceID: UUID, sortOrder: Int = 0) throws -> WorkspaceResource {
        guard url.isFileURL else { throw ResourceFactoryError.notAFileURL }
        let didStart = url.startAccessingSecurityScopedResource()
        defer { if didStart { url.stopAccessingSecurityScopedResource() } }

        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .contentTypeKey])
        let displayName = FileManager.default.displayName(atPath: url.path)

        let target: ResourceTarget
        var name = displayName
        if values.contentType?.conforms(to: .applicationBundle) == true {
            guard let bundleID = Bundle(url: url)?.bundleIdentifier else {
                throw ResourceFactoryError.missingBundleIdentifier(displayName)
            }
            target = .application(bundleID: bundleID, lastKnownURL: url)
            if name.hasSuffix(".app") { name.removeLast(4) }
        } else if values.isDirectory == true, values.isPackage != true {
            target = .folder(bookmark: try bookmarks.makeBookmark(for: url), lastKnownPath: url.path)
        } else {
            target = .file(bookmark: try bookmarks.makeBookmark(for: url), lastKnownPath: url.path)
        }
        return WorkspaceResource(workspaceID: workspaceID, displayName: name, target: target, sortOrder: sortOrder)
    }

    public func makeURLResource(_ input: String, displayName: String? = nil, workspaceID: UUID, sortOrder: Int = 0) throws -> WorkspaceResource {
        let url = try WebURL.parse(input)
        let trimmedName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = trimmedName.isEmpty ? (url.host() ?? url.absoluteString) : trimmedName
        return WorkspaceResource(workspaceID: workspaceID, displayName: name, target: .url(url), sortOrder: sortOrder)
    }
}
