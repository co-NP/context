import Foundation
import ContextDomain

/// Creates and resolves bookmarks for files and folders (§11.2).
///
/// Context ships sandboxed, so bookmarks are security-scoped. When the
/// binary runs outside the sandbox (for example `swift run`), creating a
/// security-scoped bookmark can fail, so a plain bookmark is the fallback.
public struct BookmarkService: Sendable {
    public enum Location: Sendable, Equatable {
        case found(URL)
        case unavailable(ResourceAvailability)
    }

    public init() {}

    public func makeBookmark(for url: URL) throws -> Data {
        let didStart = url.startAccessingSecurityScopedResource()
        defer { if didStart { url.stopAccessingSecurityScopedResource() } }
        do {
            return try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        } catch {
            return try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        }
    }

    /// Resolves a bookmark and checks that the item still exists and is
    /// not in the Trash.
    public func locate(bookmark: Data, lastKnownPath: String) -> Location {
        guard let url = resolve(bookmark) else {
            // A broken bookmark for an item that still exists can be relinked.
            return FileManager.default.fileExists(atPath: lastKnownPath)
                ? .unavailable(.needsRelink)
                : .unavailable(.missing)
        }
        let didStart = url.startAccessingSecurityScopedResource()
        defer { if didStart { url.stopAccessingSecurityScopedResource() } }

        if isInTrash(url) || !FileManager.default.fileExists(atPath: url.path) {
            return .unavailable(.missing)
        }
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            return .unavailable(.permissionDenied)
        }
        return .found(url)
    }

    /// A fresh bookmark when the stored one is stale but still finds the
    /// item, for example after it was moved or renamed. Nil otherwise.
    public func refreshed(_ bookmark: Data) -> (bookmark: Data, path: String)? {
        var isStale = false
        guard let url = (try? URL(
            resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
            relativeTo: nil, bookmarkDataIsStale: &isStale
        )) ?? (try? URL(
            resolvingBookmarkData: bookmark, options: [.withoutUI],
            relativeTo: nil, bookmarkDataIsStale: &isStale
        )), isStale, !isInTrash(url) else { return nil }
        let didStart = url.startAccessingSecurityScopedResource()
        defer { if didStart { url.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: url.path),
              let fresh = try? makeBookmark(for: url)
        else { return nil }
        return (fresh, url.path)
    }

    private func resolve(_ bookmark: Data) -> URL? {
        // Stale bookmarks still resolve to the right item. Refreshing them is
        // part of the relink flow (Milestone 4).
        var isStale = false
        if let url = try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withSecurityScope, .withoutUI],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) {
            return url
        }
        return try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &isStale)
    }

    private func isInTrash(_ url: URL) -> Bool {
        url.standardizedFileURL.pathComponents.contains(".Trash")
    }
}
