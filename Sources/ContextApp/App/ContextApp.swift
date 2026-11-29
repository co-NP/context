import AppKit
import SwiftUI
import ContextApplication

@main
struct ContextApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store: WorkspaceStore
    @State private var shortcuts: ShortcutManager
    @State private var settings = AppSettings()

    init() {
        let store = AppEnvironment.makeStore()
        LinkRouter.handler = { [weak store] url in store?.handle(url: url) }
        _store = State(initialValue: store)
        _shortcuts = State(initialValue: ShortcutManager(store: store))
    }

    var body: some Scene {
        Window("Context", id: MainWindow.id) {
            MainView()
                .environment(store)
                .environment(shortcuts)
                .frame(minWidth: 760, minHeight: 480)
        }
        .defaultSize(width: 980, height: 640)
        .commands { ContextCommands(store: store) }

        Settings {
            SettingsView(databasePath: store.databasePath)
                .environment(store)
                .environment(settings)
                .environment(shortcuts)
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

/// Delivers contextapp:// links from AppKit to the store.
@MainActor
enum LinkRouter {
    static var handler: ((URL) -> Void)?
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

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == URLCommand.scheme {
            LinkRouter.handler?(url)
        }
    }

    /// Clicking the Dock icon with no windows open brings the main window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { MainWindow.show() }
        return true
    }
}
