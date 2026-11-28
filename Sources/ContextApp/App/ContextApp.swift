import AppKit
import SwiftUI

@main
struct ContextApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = AppEnvironment.makeStore()
    @State private var settings = AppSettings()

    var body: some Scene {
        Window("Context", id: MainWindow.id) {
            MainView()
                .environment(store)
                .frame(minWidth: 760, minHeight: 480)
        }
        .defaultSize(width: 980, height: 640)
        .commands { ContextCommands(store: store) }

        Settings {
            SettingsView(databasePath: store.databasePath)
                .environment(settings)
        }

        Window("About Context", id: AboutView.windowID) {
            AboutView(databasePath: store.databasePath)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultPosition(.center)
        .commandsRemoved()

        // §7.6: a small menu, not a second copy of the app.
        MenuBarExtra("Context", systemImage: "square.stack.3d.up", isInserted: $settings.showMenuBarIcon) {
            MenuBarContent()
                .environment(store)
        }
        .menuBarExtraStyle(.menu)
    }
}

/// Lets AppKit callbacks reopen the main window, which only SwiftUI can do.
@MainActor
enum MainWindow {
    static let id = "main"
    static var open: (() -> Void)?

    static func show() {
        open?()
        NSApp.activate()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when the binary runs outside an app bundle (swift run).
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    /// With the menu bar item shown, Context keeps running after its window closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !Preferences.showMenuBarIcon
    }

    /// Clicking the Dock icon with no windows open brings the main window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { MainWindow.show() }
        return true
    }
}
