import AppKit
import ServiceManagement
import SwiftUI
import ContextApplication
import ContextDomain
import ContextInfrastructure

/// Settings (§14), in the standard tabbed layout.
struct SettingsView: View {
    let databasePath: String

    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
            ShortcutSettings()
                .tabItem { Label("Shortcuts", systemImage: "keyboard") }
            ActivationSettings()
                .tabItem { Label("Activation", systemImage: "play.circle") }
            WindowSettings()
                .tabItem { Label("Windows", systemImage: "macwindow.on.rectangle") }
            TemplateSettings()
                .tabItem { Label("Templates", systemImage: "square.on.square.dashed") }
            AdvancedSettings(databasePath: databasePath)
                .tabItem { Label("Advanced", systemImage: "slider.horizontal.3") }
        }
        .frame(width: 520)
    }
}

private struct GeneralSettings: View {
    @Environment(AppSettings.self) private var settings
    @Environment(WorkspaceStore.self) private var store
    @AppStorage(Preferences.launchBehaviorKey) private var launchBehavior: Preferences.LaunchBehavior = .showLastUsed
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginMessage: String?

    var body: some View {
        @Bindable var settings = settings
        @Bindable var store = store
        Form {
            Section {
                Toggle("Open Context at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
                if let loginMessage {
                    Text(loginMessage).font(.caption).foregroundStyle(.secondary)
                    Button("Open Login Items Settings") { SMAppService.openSystemSettingsLoginItems() }
                }
                Toggle("Show Context in the menu bar", isOn: $settings.showMenuBarIcon)
            } footer: {
                Text("While the menu bar item is shown, Context keeps running after you close its window.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker("When Context opens", selection: $launchBehavior) {
                    ForEach(Preferences.LaunchBehavior.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Default workspace", selection: $store.defaultWorkspaceID) {
                    Text("None").tag(UUID?.none)
                    ForEach(store.activeWorkspaces) { workspace in
                        Text(workspace.name).tag(Optional(workspace.id))
                    }
                }
            } footer: {
                Text("Activating the default workspace at login opens its apps and documents automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginMessage = SMAppService.mainApp.status == .requiresApproval
                ? "Allow Context in System Settings → General → Login Items."
                : nil
        } catch {
            loginMessage = "Could not change the login item: \(error.localizedDescription)"
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

private struct ShortcutSettings: View {
    @Environment(ShortcutManager.self) private var shortcuts

    var body: some View {
        Form {
            Section {
                ForEach(ShortcutManager.Action.allCases) { action in
                    LabeledContent(action.title) {
                        ShortcutRecorder(
                            shortcut: shortcuts.actionShortcuts[action],
                            isUnavailable: shortcuts.isUnavailable(action)
                        ) { shortcuts.set($0, for: action) }
                    }
                }
            } footer: {
                Text("These work from any app. To activate a workspace from any app, give it a shortcut in its Edit sheet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ActivationSettings: View {
    @AppStorage(Preferences.optionalResourcesKey)
    private var optionalResources: ActivationPolicy.OptionalResources = .open
    @AppStorage(Preferences.confirmBeforeActivationKey)
    private var confirmBeforeActivation = false
    @AppStorage(Preferences.maxConcurrentOperationsKey)
    private var maxConcurrentOperations = ActivationPolicy.default.maxConcurrentOperations
    @AppStorage(Preferences.allowLinkActivationKey)
    private var allowLinkActivation = false

    var body: some View {
        Form {
            Section {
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
            Section {
                Toggle("Let links activate workspaces without asking", isOn: $allowLinkActivation)
            } header: {
                Text("Links and Shortcuts")
            } footer: {
                Text("Other apps, scripts, and the Shortcuts app can use links such as contextapp://activate?name=Thesis. Use “Copy Activation Link” on a workspace to get its link. Unless allowed here, Context shows what it will open and asks first.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct WindowSettings: View {
    @AppStorage(Preferences.restoreWindowsKey) private var restoreWindows = false
    @State private var hasAccessibilityAccess = AccessibilityWindowService.isTrusted

    var body: some View {
        Form {
            Section {
                LabeledContent("Accessibility access") {
                    HStack {
                        Label(
                            hasAccessibilityAccess ? "Allowed" : "Not allowed",
                            systemImage: hasAccessibilityAccess ? "checkmark.circle.fill" : "minus.circle"
                        )
                        .foregroundStyle(hasAccessibilityAccess ? .green : .secondary)
                        if !hasAccessibilityAccess {
                            Button("Allow…") {
                                AccessibilityWindowService.requestAccess()
                                NSWorkspace.shared.open(AccessibilityWindowService.accessibilitySettingsURL)
                            }
                        }
                    }
                }
                Toggle("Restore window positions when activating", isOn: $restoreWindows)
                    .disabled(!hasAccessibilityAccess)
            } header: {
                Text("Window Restoration (Experimental)")
            } footer: {
                Text("Context uses Accessibility only to read and set the position and size of windows that belong to apps in your workspaces. It never reads window titles or contents. Window positions come from snapshots saved with “Include window positions”. Everything else in Context works without this access, and you can turn it off at any time in System Settings → Privacy & Security → Accessibility.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // The user grants access in System Settings, then comes back.
            hasAccessibilityAccess = AccessibilityWindowService.isTrusted
        }
    }
}

private struct TemplateSettings: View {
    @Environment(WorkspaceStore.self) private var store

    var body: some View {
        Form {
            Section {
                if store.templates.isEmpty {
                    Text("No templates yet. Use “Save as Template…” on a workspace to make one.")
                        .foregroundStyle(.secondary)
                }
                ForEach(store.templates) { template in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(template.name)
                            Text(template.createdAt, format: .dateTime.day().month().year())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            Task { await store.deleteTemplate(template) }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("Delete template")
                        .accessibilityLabel("Delete template \(template.name)")
                    }
                }
            } footer: {
                Text("Create a workspace from a template with File → New from Template.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct AdvancedSettings: View {
    let databasePath: String
    @Environment(WorkspaceStore.self) private var store

    var body: some View {
        Form {
            Section("Storage") {
                LabeledContent("Database") {
                    Text(databasePath)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(3)
                        .truncationMode(.middle)
                }
            }
            Section {
                Button("Export Diagnostics…") { Task { await store.exportDiagnostics() } }
            } header: {
                Text("Diagnostics")
            } footer: {
                Text("A file for reporting problems. It contains counts and results only: no workspace names, file paths, web addresses, or notes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

extension Preferences.LaunchBehavior: Identifiable {
    var id: String { rawValue }
}
