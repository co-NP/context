import AppKit

/// The NSWorkspace calls Context uses, kept on the main actor (§11.1).
@MainActor
public enum SystemWorkspace {
    public static func applicationURL(bundleID: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    public static func applicationName(bundleID: String) -> String? {
        applicationURL(bundleID: bundleID).map {
            FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "")
        }
    }

    public static func runningBundleIDs() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    public static func isRunning(bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    static func launchApplication(at url: URL) async throws {
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    static func open(_ url: URL, withApplicationAt applicationURL: URL?) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        if let applicationURL {
            _ = try await NSWorkspace.shared.open([url], withApplicationAt: applicationURL, configuration: configuration)
        } else {
            _ = try await NSWorkspace.shared.open(url, configuration: configuration)
        }
    }
}
