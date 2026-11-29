import AppKit
import ApplicationServices
import ContextDomain
import ContextApplication

/// Reads and sets window positions through the Accessibility API (§11.3,
/// §11.4). It touches only window position and size, never window titles
/// or contents, and does nothing until the user grants permission.
public struct AccessibilityWindowService: WindowLayoutService {
    /// How long to wait for a newly launched app to show a window.
    private let windowTimeout: Duration

    public init(windowTimeout: Duration = .seconds(4)) {
        self.windowTimeout = windowTimeout
    }

    // MARK: Permission

    public static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that adds Context to the Accessibility list.
    @MainActor
    public static func requestAccess() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    public static let accessibilitySettingsURL =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    public func isAvailable() async -> Bool { Self.isTrusted }

    // MARK: Capture

    public func captureLayout(bundleIDs: [String]) async -> [String: WindowMetadata] {
        guard Self.isTrusted else { return [:] }
        return await MainActor.run {
            var layouts: [String: WindowMetadata] = [:]
            for bundleID in bundleIDs {
                guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
                      let window = Self.mainWindow(of: app.processIdentifier),
                      let frame = Self.frame(of: window)
                else { continue }
                layouts[bundleID.lowercased()] = WindowMetadata(
                    applicationBundleID: bundleID,
                    frame: WindowFrame(x: frame.origin.x, y: frame.origin.y, width: frame.width, height: frame.height),
                    displayUUID: Self.displayUUID(containing: frame)
                )
            }
            return layouts
        }
    }

    // MARK: Restore

    public func restore(_ metadata: WindowMetadata) async -> (outcome: ResourceOutcome, message: String) {
        guard Self.isTrusted else {
            return (.unsupported, "Window not restored: Accessibility access is off.")
        }
        guard let saved = metadata.frame else {
            return (.unsupported, "No window position was recorded.")
        }
        let target = CGRect(x: saved.x, y: saved.y, width: saved.width, height: saved.height)
        if let display = metadata.displayUUID, !Self.connectedDisplayUUIDs().contains(display) {
            return (.unsupported, "Window not moved: its display is not connected.")
        }

        // A newly launched app may take a moment to open its window.
        let deadline = ContinuousClock.now + windowTimeout
        while true {
            let result = await MainActor.run { Self.move(bundleID: metadata.applicationBundleID, to: target) }
            if let result { return result }
            if ContinuousClock.now >= deadline {
                return (.unsupported, "Window not restored: the app did not show a window in time.")
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// Returns nil when the app has no window yet.
    @MainActor
    private static func move(bundleID: String, to target: CGRect) -> (outcome: ResourceOutcome, message: String)? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
              let window = mainWindow(of: app.processIdentifier)
        else { return nil }

        var position = target.origin
        var size = target.size
        guard let positionValue = AXValueCreate(.cgPoint, &position),
              let sizeValue = AXValueCreate(.cgSize, &size)
        else { return (.failed, "Window not restored: invalid position.") }

        let moved = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, positionValue)
        let resized = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        guard moved == .success else {
            return (.unsupported, "This app does not allow Context to move its window.")
        }

        guard let actual = frame(of: window) else {
            return (.requested, "Window move requested.")
        }
        if framesMatch(actual, target) {
            return (.confirmed, "Window restored.")
        }
        // Some apps enforce their own minimum or fixed sizes.
        return (.requested, resized == .success
            ? "Window moved; the app adjusted its size."
            : "Window moved; this app does not allow resizing.")
    }

    // MARK: Accessibility helpers

    @MainActor
    private static func mainWindow(of pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        if let main: AXUIElement = attribute(app, kAXMainWindowAttribute) { return main }
        if let focused: AXUIElement = attribute(app, kAXFocusedWindowAttribute) { return focused }
        let windows: [AXUIElement]? = attribute(app, kAXWindowsAttribute)
        return windows?.first { window in
            let subrole: String? = attribute(window, kAXSubroleAttribute)
            return subrole == (kAXStandardWindowSubrole as String)
        }
    }

    @MainActor
    private static func frame(of window: AXUIElement) -> CGRect? {
        guard let positionValue: AXValue = attribute(window, kAXPositionAttribute),
              let sizeValue: AXValue = attribute(window, kAXSizeAttribute)
        else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue, .cgPoint, &position),
              AXValueGetValue(sizeValue, .cgSize, &size)
        else { return nil }
        return CGRect(origin: position, size: size)
    }

    @MainActor
    private static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    // MARK: Displays and geometry

    /// Within two points, which absorbs rounding by the window server.
    static func framesMatch(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 2) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    /// The stable UUID of the display containing the frame's center. Both
    /// Accessibility and CGDisplay use top-left-origin global coordinates.
    static func displayUUID(containing frame: CGRect) -> String? {
        var display = CGDirectDisplayID()
        var count: UInt32 = 0
        let center = CGPoint(x: frame.midX, y: frame.midY)
        guard CGGetDisplaysWithPoint(center, 1, &display, &count) == .success, count > 0 else { return nil }
        return uuidString(for: display)
    }

    static func connectedDisplayUUIDs() -> Set<String> {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else { return [] }
        return Set(displays.prefix(Int(count)).compactMap(uuidString(for:)))
    }

    private static func uuidString(for display: CGDirectDisplayID) -> String? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }
}
