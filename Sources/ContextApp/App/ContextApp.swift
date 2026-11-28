import AppKit
import SwiftUI

@main
struct ContextApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = AppEnvironment.makeStore()

    var body: some Scene {
        Window("Context", id: "main") {
            MainView()
                .environment(store)
                .frame(minWidth: 760, minHeight: 480)
        }
        .defaultSize(width: 980, height: 640)
        .commands { ContextCommands(store: store) }

        Settings {
            SettingsView(databasePath: store.databasePath)
        }

        Window("About Context", id: AboutView.windowID) {
            AboutView(databasePath: store.databasePath)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultPosition(.center)
        .commandsRemoved()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when the binary runs outside an app bundle (swift run).
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
