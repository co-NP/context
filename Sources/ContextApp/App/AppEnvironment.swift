import Foundation
import ContextApplication
import ContextInfrastructure

/// Composes the app's services (§8.1).
@MainActor
enum AppEnvironment {
    /// `CONTEXT_DATABASE_PATH` overrides the location, for testing.
    static let databaseURL: URL = {
        if let override = ProcessInfo.processInfo.environment["CONTEXT_DATABASE_PATH"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        let support = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )) ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Context", isDirectory: true).appendingPathComponent("Context.sqlite")
    }()

    static func makeStore() -> WorkspaceStore {
        let bookmarks = BookmarkService()
        var activator: any ResourceActivator = ActivatorRegistry.system(bookmarks: bookmarks)
        #if DEBUG
        if ScreenshotCapture.isEnabled { activator = DemoActivator() }
        #endif

        let database: SQLiteStore
        var startupError: String?
        do {
            try FileManager.default.createDirectory(
                at: databaseURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            database = try SQLiteStore(path: databaseURL.path)
        } catch {
            // Keep the app usable and say clearly that nothing will be saved.
            startupError = "\(error.localizedDescription)\n\nChanges made now will not be saved."
            database = try! SQLiteStore.inMemory()
        }

        let windows = AccessibilityWindowService()
        let engine = ActivationEngine(
            activator: activator,
            history: database,
            windows: windows,
            runningApplications: { await SystemWorkspace.runningBundleIDs() }
        )
        return WorkspaceStore(
            repository: database,
            engine: engine,
            activator: activator,
            factory: ResourceFactory(bookmarks: bookmarks),
            windows: windows,
            databasePath: databaseURL.path,
            startupError: startupError
        )
    }
}
