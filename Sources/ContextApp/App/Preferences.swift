import Foundation
import Observation
import ContextDomain

/// Settings that scenes bind to directly. Binding a scene such as
/// `MenuBarExtra(isInserted:)` to `@AppStorage` in the `App` makes SwiftUI
/// rebuild the menus endlessly, so the value lives here and is saved on change.
@MainActor
@Observable
final class AppSettings {
    var showMenuBarIcon = Preferences.showMenuBarIcon {
        didSet { UserDefaults.standard.set(showMenuBarIcon, forKey: Preferences.showMenuBarIconKey) }
    }
}

/// Basic preferences (§14). Stored in UserDefaults; read at activation time.
enum Preferences {
    static let optionalResourcesKey = "activation.optionalResources"
    static let confirmBeforeActivationKey = "activation.confirmBeforeActivation"
    static let maxConcurrentOperationsKey = "activation.maxConcurrentOperations"
    static let concurrencyRange = 1...6
    static let showMenuBarIconKey = "general.showMenuBarIcon"

    /// On by default (§14).
    static var showMenuBarIcon: Bool {
        UserDefaults.standard.object(forKey: showMenuBarIconKey) as? Bool ?? true
    }

    static var confirmBeforeActivation: Bool {
        UserDefaults.standard.bool(forKey: confirmBeforeActivationKey)
    }

    static var activationPolicy: ActivationPolicy {
        let defaults = UserDefaults.standard
        let optional = defaults.string(forKey: optionalResourcesKey)
            .flatMap(ActivationPolicy.OptionalResources.init(rawValue:)) ?? .open
        let limit = defaults.object(forKey: maxConcurrentOperationsKey) as? Int
            ?? ActivationPolicy.default.maxConcurrentOperations
        return ActivationPolicy(
            optionalResources: optional,
            maxConcurrentOperations: min(max(limit, concurrencyRange.lowerBound), concurrencyRange.upperBound)
        )
    }
}
