import Foundation
import UniformTypeIdentifiers
import ContextDomain

public enum ResourceFactoryError: Error, Equatable, LocalizedError {
    case notAFileURL
    case missingBundleIdentifier(String)
    case notRelinkable
    case wrongKind(expected: String)

    public var errorDescription: String? {
        switch self {
        case .notAFileURL: "Only files, folders, and applications can be added this way."
        case .missingBundleIdentifier(let name): "“\(name)” does not have a bundle identifier, so Context cannot launch it reliably."
        case .notRelinkable: "Only files and folders can be relinked."
        case .wrongKind(let expected): "Choose \(expected) to relink this item."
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

    /// Points a file or folder resource at a new location, keeping its
    /// identity, mode, and note (§11.2).
    public func relinked(_ resource: WorkspaceResource, to url: URL, at date: Date = Date()) throws -> WorkspaceResource {
        guard url.isFileURL else { throw ResourceFactoryError.notAFileURL }
        let didStart = url.startAccessingSecurityScopedResource()
        defer { if didStart { url.stopAccessingSecurityScopedResource() } }

        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        let isFolder = values.isDirectory == true && values.isPackage != true

        var updated = resource
        let oldPath: String
        switch resource.target {
        case .file(_, let path):
            guard !isFolder else { throw ResourceFactoryError.wrongKind(expected: "a file") }
            updated.target = .file(bookmark: try bookmarks.makeBookmark(for: url), lastKnownPath: url.path)
            oldPath = path
        case .folder(_, let path):
            guard isFolder else { throw ResourceFactoryError.wrongKind(expected: "a folder") }
            updated.target = .folder(bookmark: try bookmarks.makeBookmark(for: url), lastKnownPath: url.path)
            oldPath = path
        case .application, .url, .integration:
            throw ResourceFactoryError.notRelinkable
        }

        // Keep a custom name; follow the item's name if it was the default.
        let oldName = (oldPath as NSString).lastPathComponent
        if resource.displayName == oldName || resource.displayName == (oldName as NSString).deletingPathExtension {
            updated.displayName = FileManager.default.displayName(atPath: url.path)
        }
        updated.updatedAt = date
        return updated
    }

    /// The resource with a refreshed bookmark and path if its bookmark was
    /// stale; nil when nothing needs to change.
    public func refreshingBookmark(of resource: WorkspaceResource, at date: Date = Date()) -> WorkspaceResource? {
        var updated = resource
        switch resource.target {
        case .file(let bookmark, _):
            guard let fresh = bookmarks.refreshed(bookmark) else { return nil }
            updated.target = .file(bookmark: fresh.bookmark, lastKnownPath: fresh.path)
        case .folder(let bookmark, _):
            guard let fresh = bookmarks.refreshed(bookmark) else { return nil }
            updated.target = .folder(bookmark: fresh.bookmark, lastKnownPath: fresh.path)
        case .application, .url, .integration:
            return nil
        }
        updated.updatedAt = date
        return updated
    }

    public func makeURLResource(_ input: String, displayName: String? = nil, workspaceID: UUID, sortOrder: Int = 0) throws -> WorkspaceResource {
        let url = try WebURL.parse(input)
        let trimmedName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = trimmedName.isEmpty ? (url.host() ?? url.absoluteString) : trimmedName
        return WorkspaceResource(workspaceID: workspaceID, displayName: name, target: .url(url), sortOrder: sortOrder)
    }
}
