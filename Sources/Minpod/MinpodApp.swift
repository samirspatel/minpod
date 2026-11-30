import SwiftUI
import MinpodKit
import MinpodUI

@main
struct MinpodApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 920, minHeight: 540)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Playlist…") {
                    NotificationCenter.default.post(name: .minpodNewPlaylist, object: nil)
                }
                .keyboardShortcut("n")
            }
            CommandGroup(after: .pasteboard) {
                Button("Get Info") {
                    NotificationCenter.default.post(name: .minpodGetInfo, object: nil)
                }
                .keyboardShortcut("i")
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        // Do not forcibly steal focus from the foreground app on launch.
        NSApp.activate(ignoringOtherApps: false)
    }
}
