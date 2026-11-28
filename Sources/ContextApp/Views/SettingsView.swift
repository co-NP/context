import SwiftUI
import ContextDomain

struct SettingsView: View {
    let databasePath: String

    @AppStorage(Preferences.optionalResourcesKey)
    private var optionalResources: ActivationPolicy.OptionalResources = .open
    @AppStorage(Preferences.confirmBeforeActivationKey)
    private var confirmBeforeActivation = false
    @AppStorage(Preferences.maxConcurrentOperationsKey)
    private var maxConcurrentOperations = ActivationPolicy.default.maxConcurrentOperations
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Toggle("Show Context in the menu bar", isOn: $settings.showMenuBarIcon)
            } header: {
                Text("General")
            } footer: {
                Text("While the menu bar item is shown, Context keeps running after you close its window.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Activation") {
                Toggle("Show the plan before activating", isOn: $confirmBeforeActivation)
                Picker("Optional resources", selection: $optionalResources) {
                    ForEach(ActivationPolicy.OptionalResources.allCases, id: \.self) { policy in
                        Text(policy.label).tag(policy)
                    }
                }
                Stepper(value: $maxConcurrentOperations, in: Preferences.concurrencyRange) {
                    LabeledContent("Open at the same time", value: "\(maxConcurrentOperations)")
                }
            }
            Section("Storage") {
                LabeledContent("Database") {
                    Text(databasePath)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(3)
                        .truncationMode(.middle)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}
