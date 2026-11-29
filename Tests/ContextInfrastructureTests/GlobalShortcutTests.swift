import Carbon.HIToolbox
import Foundation
import Testing
@testable import ContextInfrastructure

private func shortcut(_ keyCode: Int, _ modifiers: Int, _ label: String) -> GlobalShortcut {
    GlobalShortcut(keyCode: UInt32(keyCode), carbonModifiers: UInt32(modifiers), keyLabel: label)
}

@Suite("Global shortcuts")
struct GlobalShortcutTests {
    @Test func displaysModifiersInStandardOrder() {
        let all = shortcut(kVK_ANSI_K, cmdKey | shiftKey | optionKey | controlKey, "K")
        #expect(all.displayString == "⌃⌥⇧⌘K")
        #expect(shortcut(kVK_F5, 0, "F5").displayString == "F5")
    }

    @Test func requiresAModifierUnlessFunctionKey() {
        #expect(!shortcut(kVK_ANSI_K, 0, "K").hasRequiredModifier)
        #expect(!shortcut(kVK_ANSI_K, shiftKey, "K").hasRequiredModifier)
        #expect(shortcut(kVK_ANSI_K, optionKey, "K").hasRequiredModifier)
        #expect(shortcut(kVK_F5, 0, "F5").hasRequiredModifier)
    }

    @Test func labelsSpecialKeys() {
        #expect(GlobalShortcut.label(keyCode: kVK_Space, characters: " ") == "Space")
        #expect(GlobalShortcut.label(keyCode: kVK_F12, characters: nil) == "F12")
        #expect(GlobalShortcut.label(keyCode: kVK_ANSI_J, characters: "j") == "J")
    }

    @Test func roundTripsThroughJSON() throws {
        let value = shortcut(kVK_ANSI_K, cmdKey | controlKey, "K")
        let data = try JSONEncoder().encode(value)
        #expect(try JSONDecoder().decode(GlobalShortcut.self, from: data) == value)
    }

    @Test @MainActor func centerRejectsInvalidAndDuplicateShortcuts() throws {
        let center = GlobalShortcutCenter()
        // An unusual combination, unlikely to be taken by another app.
        let first = shortcut(kVK_F19, cmdKey | optionKey | controlKey | shiftKey, "F19")
        defer { center.remove("a"); center.remove("b") }

        #expect(throws: GlobalShortcutError.needsModifier) {
            try center.set(shortcut(kVK_ANSI_K, 0, "K"), for: "a", name: "A", action: {})
        }

        try center.set(first, for: "a", name: "Show Context", action: {})
        #expect(center.shortcut(for: "a") == first)
        #expect(throws: GlobalShortcutError.usedByContext("Show Context")) {
            try center.set(first, for: "b", name: "Other", action: {})
        }

        // Setting the same keys again under the same name is allowed.
        try center.set(first, for: "a", name: "Show Context", action: {})

        center.suspend()
        center.resume()
        #expect(center.shortcut(for: "a") == first)

        try center.set(nil, for: "a", name: "Show Context", action: {})
        #expect(center.shortcut(for: "a") == nil)
    }
}
