import Foundation
import Observation
import ContextDomain
import ContextInfrastructure

/// Global shortcuts for app actions and workspaces (AC-002, §14 Keyboard).
/// Shortcuts are preferences, so they live in UserDefaults, not the database.
@MainActor
@Observable
final class ShortcutManager {
    enum Action: String, CaseIterable, Identifiable {
        case showContext
        case commandPalette
        case snapshots

        var id: String { rawValue }

        var title: String {
            switch self {
            case .showContext: "Show Context"
            case .commandPalette: "Command Palette"
            case .snapshots: "Snapshots of the selected workspace"
            }
        }
    }

    /// §11.6: global shortcuts should be limited in number.
    static let maxWorkspaceShortcuts = 10

    private(set) var actionShortcuts: [Action: GlobalShortcut] = [:]
    private(set) var workspaceShortcuts: [UUID: GlobalShortcut] = [:]
    /// Shortcuts saved earlier that could not be registered at launch.
    private(set) var unavailable: Set<String> = []

    @ObservationIgnored private let center: GlobalShortcutCenter
    @ObservationIgnored private weak var store: WorkspaceStore?
    @ObservationIgnored private var hasStarted = false

    private static let actionsKey = "shortcuts.actions"
    private static let workspacesKey = "shortcuts.workspaces"

    init(store: WorkspaceStore, center: GlobalShortcutCenter = .shared) {
        self.store = store
        self.center = center
        actionShortcuts = Dictionary(uniqueKeysWithValues: Self.load(Self.actionsKey).compactMap { key, value in
            Action(rawValue: key).map { ($0, value) }
        })
        workspaceShortcuts = Dictionary(uniqueKeysWithValues: Self.load(Self.workspacesKey).compactMap { key, value in
            UUID(uuidString: key).map { ($0, value) }
        })
    }

    /// Registers saved shortcuts and forgets those of deleted workspaces.
    func start(existingWorkspaces: [Workspace]) {
        guard !hasStarted else { return }
        hasStarted = true
        if !existingWorkspaces.isEmpty {
            let ids = Set(existingWorkspaces.map(\.id))
            for id in workspaceShortcuts.keys where !ids.contains(id) {
                workspaceShortcuts[id] = nil
            }
            save()
        }
        for (action, shortcut) in actionShortcuts {
            register(shortcut, key: key(for: action), name: action.title) { [weak self] in self?.perform(action) }
        }
        for (id, shortcut) in workspaceShortcuts {
            let name = existingWorkspaces.first { $0.id == id }.map { "“\($0.name)”" } ?? "a workspace"
            register(shortcut, key: key(for: id), name: name) { [weak self] in self?.activateWorkspace(id) }
        }
    }

    // MARK: Changing shortcuts

    /// Returns an error message, or nil on success.
    func set(_ shortcut: GlobalShortcut?, for action: Action) -> String? {
        do {
            try center.set(shortcut, for: key(for: action), name: action.title) { [weak self] in self?.perform(action) }
            actionShortcuts[action] = shortcut
            unavailable.remove(key(for: action))
            save()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Returns an error message, or nil on success.
    func set(_ shortcut: GlobalShortcut?, forWorkspace workspace: Workspace) -> String? {
        if shortcut != nil, workspaceShortcuts[workspace.id] == nil,
           workspaceShortcuts.count >= Self.maxWorkspaceShortcuts {
            return "Up to \(Self.maxWorkspaceShortcuts) workspaces can have shortcuts. Remove one first."
        }
        do {
            try center.set(shortcut, for: key(for: workspace.id), name: "“\(workspace.name)”") { [weak self] in
                self?.activateWorkspace(workspace.id)
            }
            workspaceShortcuts[workspace.id] = shortcut
            unavailable.remove(key(for: workspace.id))
            save()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func workspaceDeleted(_ id: UUID) {
        center.remove(key(for: id))
        workspaceShortcuts[id] = nil
        save()
    }

    func isUnavailable(_ action: Action) -> Bool { unavailable.contains(key(for: action)) }
    func isUnavailable(workspaceID: UUID) -> Bool { unavailable.contains(key(for: workspaceID)) }

    /// While recording, existing shortcuts are released so they can be typed.
    func beginRecording() { center.suspend() }
    func endRecording() { center.resume() }

    // MARK: Performing

    private func perform(_ action: Action) {
        guard let store else { return }
        MainWindow.show()
        guard !store.isPresentingModal else { return }
        switch action {
        case .showContext:
            break
        case .commandPalette:
            if !store.isShowingPalette { store.toggleCommandPalette() }
        case .snapshots:
            store.showSnapshots()
        }
    }

    private func activateWorkspace(_ id: UUID) {
        guard let store else { return }
        guard let workspace = store.workspaces.first(where: { $0.id == id }) else {
            workspaceDeleted(id)
            return
        }
        MainWindow.show()
        store.selectedWorkspaceID = id
        guard !store.isPresentingModal else { return }
        store.beginActivation(of: workspace)
    }

    // MARK: Storage

    private func register(_ shortcut: GlobalShortcut, key: String, name: String, action: @escaping @MainActor () -> Void) {
        do {
            try center.set(shortcut, for: key, name: name, action: action)
        } catch {
            unavailable.insert(key)
        }
    }

    private func key(for action: Action) -> String { "action.\(action.rawValue)" }
    private func key(for workspaceID: UUID) -> String { "workspace.\(workspaceID.uuidString)" }

    private func save() {
        Self.store(Dictionary(uniqueKeysWithValues: actionShortcuts.map { ($0.key.rawValue, $0.value) }), key: Self.actionsKey)
        Self.store(Dictionary(uniqueKeysWithValues: workspaceShortcuts.map { ($0.key.uuidString, $0.value) }), key: Self.workspacesKey)
    }

    private static func load(_ key: String) -> [String: GlobalShortcut] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [:] }
        return (try? JSONDecoder().decode([String: GlobalShortcut].self, from: data)) ?? [:]
    }

    private static func store(_ value: [String: GlobalShortcut], key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
