import Foundation
import ContextDomain
import ContextApplication

/// Launches applications by bundle identifier, reusing running instances.
public struct ApplicationActivator: ResourceActivator {
    public init() {}

    public func availability(of resource: WorkspaceResource) async -> ResourceAvailability {
        guard case .application(let bundleID, _) = resource.target else { return .unsupported }
        return await SystemWorkspace.applicationURL(bundleID: bundleID) == nil ? .applicationNotInstalled : .available
    }

    public func activate(_ resource: WorkspaceResource, context: ActivationContext) async throws -> ResourceActivationResult {
        let startedAt = Date()
        guard case .application(let bundleID, _) = resource.target else {
            throw ResourceActivationError.unavailable(.unsupported)
        }
        if await SystemWorkspace.isRunning(bundleID: bundleID) {
            return ResourceActivationResult(resource: resource, outcome: .confirmed, message: "Already running.", startedAt: startedAt)
        }
        guard let url = await SystemWorkspace.applicationURL(bundleID: bundleID) else {
            throw ResourceActivationError.unavailable(.applicationNotInstalled)
        }
        try await SystemWorkspace.launchApplication(at: url)
        // openApplication returns a running application, so this is observed.
        return ResourceActivationResult(resource: resource, outcome: .confirmed, message: "Launched.", startedAt: startedAt)
    }
}

/// Opens files and folders from their bookmarks, optionally with a
/// preferred application (RS-013).
public struct DocumentActivator: ResourceActivator {
    private let bookmarks: BookmarkService

    public init(bookmarks: BookmarkService = BookmarkService()) {
        self.bookmarks = bookmarks
    }

    public func availability(of resource: WorkspaceResource) async -> ResourceAvailability {
        guard let (bookmark, path) = Self.bookmark(in: resource.target) else { return .unsupported }
        if case .unavailable(let reason) = bookmarks.locate(bookmark: bookmark, lastKnownPath: path) {
            return reason
        }
        if let bundleID = resource.preferredApplicationBundleID,
           await SystemWorkspace.applicationURL(bundleID: bundleID) == nil {
            return .applicationNotInstalled
        }
        return .available
    }

    public func activate(_ resource: WorkspaceResource, context: ActivationContext) async throws -> ResourceActivationResult {
        let startedAt = Date()
        guard let (bookmark, path) = Self.bookmark(in: resource.target) else {
            throw ResourceActivationError.unavailable(.unsupported)
        }
        let url: URL
        switch bookmarks.locate(bookmark: bookmark, lastKnownPath: path) {
        case .found(let found): url = found
        case .unavailable(let reason): throw ResourceActivationError.unavailable(reason)
        }

        var applicationURL: URL?
        var applicationName: String?
        if let bundleID = resource.preferredApplicationBundleID {
            guard let found = await SystemWorkspace.applicationURL(bundleID: bundleID) else {
                throw ResourceActivationError.unavailable(.applicationNotInstalled)
            }
            applicationURL = found
            applicationName = await SystemWorkspace.applicationName(bundleID: bundleID)
        }

        let didStart = url.startAccessingSecurityScopedResource()
        defer { if didStart { url.stopAccessingSecurityScopedResource() } }
        try await SystemWorkspace.open(url, withApplicationAt: applicationURL)

        // macOS accepted the request; Context cannot see whether the
        // document actually opened, so this is `requested` (§10.4).
        let message = applicationName.map { "Sent to \($0)." } ?? "Open request sent."
        return ResourceActivationResult(resource: resource, outcome: .requested, message: message, startedAt: startedAt)
    }

    private static func bookmark(in target: ResourceTarget) -> (Data, String)? {
        switch target {
        case .file(let bookmark, let path), .folder(let bookmark, let path): (bookmark, path)
        default: nil
        }
    }
}

/// Opens web addresses in the default browser (AC-005, §11.5).
public struct URLActivator: ResourceActivator {
    public init() {}

    public func availability(of resource: WorkspaceResource) async -> ResourceAvailability {
        guard case .url(let url) = resource.target, (try? WebURL.validate(url)) != nil else { return .unsupported }
        return .available
    }

    public func activate(_ resource: WorkspaceResource, context: ActivationContext) async throws -> ResourceActivationResult {
        let startedAt = Date()
        guard case .url(let url) = resource.target else {
            throw ResourceActivationError.unavailable(.unsupported)
        }
        try WebURL.validate(url)
        try await SystemWorkspace.open(url, withApplicationAt: nil)
        return ResourceActivationResult(
            resource: resource, outcome: .requested, message: "Opened in the default browser.", startedAt: startedAt
        )
    }
}

extension ActivatorRegistry {
    /// The activators for v1 resource types.
    public static func system(bookmarks: BookmarkService = BookmarkService()) -> ActivatorRegistry {
        let documents = DocumentActivator(bookmarks: bookmarks)
        return ActivatorRegistry([
            .application: ApplicationActivator(),
            .file: documents,
            .folder: documents,
            .url: URLActivator(),
        ])
    }
}
