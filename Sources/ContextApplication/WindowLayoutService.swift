import Foundation
import ContextDomain

/// Best-effort window placement (§11.4). Optional: activation and snapshots
/// work without it, and it needs the user's Accessibility permission.
public protocol WindowLayoutService: Sendable {
    /// True when the user has granted the permission this service needs.
    func isAvailable() async -> Bool
    /// Current window positions of the running applications among
    /// `bundleIDs`, keyed by lowercased bundle identifier.
    func captureLayout(bundleIDs: [String]) async -> [String: WindowMetadata]
    /// Moves the application's window to the recorded position.
    func restore(_ metadata: WindowMetadata) async -> (outcome: ResourceOutcome, message: String)
}
