import AppKit
import Carbon.HIToolbox

/// A key combination that works from any app (§11.6).
public struct GlobalShortcut: Codable, Hashable, Sendable {
    public var keyCode: UInt32
    /// Carbon modifier flags (cmdKey, optionKey, controlKey, shiftKey).
    public var carbonModifiers: UInt32
    /// The key's label at the time it was recorded, such as "K" or "F5".
    public var keyLabel: String

    public init(keyCode: UInt32, carbonModifiers: UInt32, keyLabel: String) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.keyLabel = keyLabel
    }

    public init?(event: NSEvent) {
        guard event.type == .keyDown else { return nil }
        self.init(
            keyCode: UInt32(event.keyCode),
            carbonModifiers: Self.carbonModifiers(from: event.modifierFlags),
            keyLabel: Self.label(keyCode: Int(event.keyCode), characters: event.charactersIgnoringModifiers)
        )
    }

    /// In the standard macOS order: ⌃⌥⇧⌘.
    public var displayString: String {
        var result = ""
        if carbonModifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result + keyLabel
    }

    public var isFunctionKey: Bool { Self.functionKeys[Int(keyCode)] != nil }

    /// Shortcuts need ⌘, ⌥, or ⌃ (or a function key), so they cannot take
    /// over ordinary typing in other apps.
    public var hasRequiredModifier: Bool {
        carbonModifiers & UInt32(cmdKey | optionKey | controlKey) != 0 || isFunctionKey
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }

    static func label(keyCode: Int, characters: String?) -> String {
        if let name = functionKeys[keyCode] ?? specialKeys[keyCode] { return name }
        let text = (characters ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return text.isEmpty ? "Key \(keyCode)" : text
    }

    static let specialKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]

    static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19",
    ]
}

public enum GlobalShortcutError: Error, Equatable, LocalizedError {
    case needsModifier
    case usedByContext(String)
    case unavailable
    case failed(Int32)

    public var errorDescription: String? {
        switch self {
        case .needsModifier:
            "Include ⌘, ⌥, or ⌃ in the shortcut, or use a function key."
        case .usedByContext(let name):
            "This shortcut is already used for \(name)."
        case .unavailable:
            "Another app or macOS already uses this shortcut. Choose another."
        case .failed(let status):
            "The shortcut could not be registered (error \(status))."
        }
    }
}

/// Registers global hot keys with the system. Uses the Carbon hot-key API,
/// which needs no Accessibility permission and works in the sandbox.
@MainActor
public final class GlobalShortcutCenter {
    public static let shared = GlobalShortcutCenter()

    private struct Registration {
        let id: UInt32
        var ref: EventHotKeyRef?
        let shortcut: GlobalShortcut
        let name: String
        let action: @MainActor () -> Void
    }

    private static let signature: OSType = 0x4354_5854 // "CTXT"
    private var registrations: [String: Registration] = [:]
    private var nextID: UInt32 = 1
    private var handler: EventHandlerRef?
    public private(set) var isSuspended = false

    public init() {}

    public func shortcut(for key: String) -> GlobalShortcut? {
        registrations[key]?.shortcut
    }

    /// Sets or, with nil, removes the shortcut stored under `key`. On
    /// failure the previous shortcut for `key` stays in place.
    public func set(
        _ shortcut: GlobalShortcut?,
        for key: String,
        name: String,
        action: @escaping @MainActor () -> Void
    ) throws {
        guard let shortcut else {
            remove(key)
            return
        }
        guard shortcut.hasRequiredModifier else { throw GlobalShortcutError.needsModifier }
        if let other = registrations.first(where: { $0.key != key && $0.value.shortcut == shortcut }) {
            throw GlobalShortcutError.usedByContext(other.value.name)
        }

        if var existing = registrations[key], existing.shortcut == shortcut {
            // Same keys: keep the system registration, update name and action.
            existing = Registration(id: existing.id, ref: existing.ref, shortcut: shortcut, name: name, action: action)
            registrations[key] = existing
            return
        }

        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        let ref = isSuspended ? nil : try register(shortcut, id: id)
        remove(key)
        registrations[key] = Registration(id: id, ref: ref, shortcut: shortcut, name: name, action: action)
    }

    public func remove(_ key: String) {
        if let registration = registrations.removeValue(forKey: key), let ref = registration.ref {
            UnregisterEventHotKey(ref)
        }
    }

    /// Releases every hot key, for example while the user records a new
    /// shortcut, so pressing an existing one can be recorded.
    public func suspend() {
        guard !isSuspended else { return }
        isSuspended = true
        for key in registrations.keys {
            if let ref = registrations[key]?.ref { UnregisterEventHotKey(ref) }
            registrations[key]?.ref = nil
        }
    }

    public func resume() {
        guard isSuspended else { return }
        isSuspended = false
        for key in registrations.keys {
            guard let registration = registrations[key] else { continue }
            registrations[key]?.ref = try? register(registration.shortcut, id: registration.id)
        }
    }

    private func register(_ shortcut: GlobalShortcut, id: UInt32) throws -> EventHotKeyRef {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.carbonModifiers,
            EventHotKeyID(signature: Self.signature, id: id),
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == eventHotKeyExistsErr { throw GlobalShortcutError.unavailable }
        guard status == noErr, let ref else { throw GlobalShortcutError.failed(status) }
        return ref
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr else { return status }
            let id = hotKeyID.id
            // Carbon delivers hot-key events on the main thread.
            MainActor.assumeIsolated { GlobalShortcutCenter.shared.fire(id) }
            return noErr
        }, 1, &eventType, nil, &handler)
    }

    private func fire(_ id: UInt32) {
        registrations.values.first { $0.id == id }?.action()
    }
}
