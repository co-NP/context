import Foundation
import ContextDomain

/// Basic preferences (§14). Stored in UserDefaults; read at activation time.
enum Preferences {
    static let optionalResourcesKey = "activation.optionalResources"
    static let confirmBeforeActivationKey = "activation.confirmBeforeActivation"
    static let maxConcurrentOperationsKey = "activation.maxConcurrentOperations"
    static let concurrencyRange = 1...6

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
