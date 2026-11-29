import AppKit

/// Closes a workspace by hiding or quitting its applications. Quitting
/// asks each app to quit normally, so apps with unsaved work can ask the
/// user first; Context never force-quits.
@MainActor
public enum ApplicationCloser {
    public enum Outcome: Sendable, Equatable {
        case hidden
        case quit
        case notRunning
        /// Asked to quit but still open, usually waiting for the user to save.
        case stillOpen
        case failed
    }

    /// The App Sandbox does not let one app quit another. Hiding works.
    public static var canQuitOtherApps: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] == nil
    }

    /// Apps Context never quits, only hides.
    static let neverQuit: Set<String> = ["com.apple.finder"]

    public static func close(bundleIDs: [String], quit: Bool) async -> [String: Outcome] {
        let own = Bundle.main.bundleIdentifier
        var outcomes: [String: Outcome] = [:]
        var quitting: [String: [NSRunningApplication]] = [:]

        for bundleID in Set(bundleIDs) where bundleID != own {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            guard !apps.isEmpty else {
                outcomes[bundleID] = .notRunning
                continue
            }
            if quit, canQuitOtherApps, !neverQuit.contains(bundleID.lowercased()) {
                apps.forEach { _ = $0.terminate() }
                quitting[bundleID] = apps
            } else {
                // hide() can report false in the sandbox even when it works,
                // so the result is checked afterwards.
                apps.forEach { _ = $0.hide() }
                outcomes[bundleID] = .hidden
            }
        }

        // Give apps a few seconds to quit or hide before checking.
        let deadline = ContinuousClock.now + .seconds(quitting.isEmpty ? 1 : 5)
        while ContinuousClock.now < deadline {
            if quitting.values.allSatisfy({ $0.allSatisfy(\.isTerminated) }) && quitting.isEmpty == false { break }
            try? await Task.sleep(for: .milliseconds(200))
        }
        for (bundleID, apps) in quitting {
            outcomes[bundleID] = apps.allSatisfy(\.isTerminated) ? .quit : .stillOpen
        }
        for (bundleID, outcome) in outcomes where outcome == .hidden {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            if !apps.allSatisfy(\.isHidden) { outcomes[bundleID] = .failed }
        }
        return outcomes
    }
}
