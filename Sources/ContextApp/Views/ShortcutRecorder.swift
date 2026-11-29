import AppKit
import Carbon.HIToolbox
import SwiftUI
import ContextInfrastructure

/// Click, then type a key combination. Escape cancels; the clear button
/// removes the shortcut. Changes apply immediately, as in System Settings.
struct ShortcutRecorder: View {
    let shortcut: GlobalShortcut?
    var isUnavailable = false
    /// Applies the change and returns an error message, or nil on success.
    let onChange: (GlobalShortcut?) -> String?

    @Environment(ShortcutManager.self) private var manager
    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            HStack(spacing: 4) {
                Button(action: toggleRecording) {
                    Text(label)
                        .monospacedDigit()
                        .frame(minWidth: 120)
                }
                .accessibilityLabel(isRecording ? "Recording shortcut. Type a key combination, or press Escape to cancel." : "Shortcut: \(shortcut?.displayString ?? "none"). Click to record.")
                if shortcut != nil, !isRecording {
                    Button {
                        apply(nil)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Remove shortcut")
                    .accessibilityLabel("Remove shortcut")
                }
            }
            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            } else if isUnavailable, !isRecording {
                Text("Not active: another app uses this shortcut.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .onDisappear(perform: stopRecording)
    }

    private var label: String {
        if isRecording { return "Type shortcut…" }
        return shortcut?.displayString ?? "Record Shortcut"
    }

    private func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        message = nil
        isRecording = true
        manager.beginRecording()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Read plain values here; NSEvent cannot cross into main-actor code.
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let isPlainEscape = Int(event.keyCode) == kVK_Escape && modifiers.subtracting(.capsLock).isEmpty
            let recorded = GlobalShortcut(event: event)
            let consumed = MainActor.assumeIsolated {
                handleKey(isPlainEscape: isPlainEscape, recorded: recorded)
            }
            return consumed ? nil : event
        }
    }

    /// Returns true when the key press was used for recording.
    private func handleKey(isPlainEscape: Bool, recorded: GlobalShortcut?) -> Bool {
        if isPlainEscape {
            stopRecording()
            return true
        }
        guard let recorded else { return false }
        guard recorded.hasRequiredModifier else {
            message = GlobalShortcutError.needsModifier.localizedDescription
            return true
        }
        stopRecording()
        apply(recorded)
        return true
    }

    private func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        manager.endRecording()
    }

    private func apply(_ value: GlobalShortcut?) {
        message = onChange(value)
    }
}
