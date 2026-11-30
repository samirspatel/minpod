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
                .disabled(model.device == nil || model.isBusy)
                Button("Add to Library…") {
                    NotificationCenter.default.post(name: .minpodAddFiles, object: nil)
                }
                .keyboardShortcut("o")
                .disabled(model.isBusy)
                Divider()
                Button("Choose Music Folder…") {
                    NotificationCenter.default.post(name: .minpodChooseMusicFolder, object: nil)
                }
                .disabled(model.isBusy)
                Button("Refresh Music Folder") {
                    NotificationCenter.default.post(name: .minpodRefreshLocal, object: nil)
                }
                .keyboardShortcut("r")
                .disabled(model.isBusy)
                Divider()
                Button("How to Turn On Disk Mode…") {
                    NotificationCenter.default.post(name: .minpodDiskModeHelp, object: nil)
                }
                Button("Eject iPod") { model.eject() }
                    .keyboardShortcut("e")
                    .disabled(model.device == nil || model.isBusy)
            }
            CommandGroup(after: .pasteboard) {
                Button("Get Info") {
                    NotificationCenter.default.post(name: .minpodGetInfo, object: nil)
                }
                .keyboardShortcut("i")
                .disabled(model.device == nil || model.isBusy)
            }
            CommandMenu("Controls") {
                Button("Previous") { model.previousTrack() }
                    .disabled(model.nowPlaying == nil)
                Button("Next") { model.nextTrack() }
                    .disabled(model.nowPlaying == nil)
                Divider()
                Button(model.shuffle ? "Turn Off Shuffle" : "Turn On Shuffle") {
                    model.toggleShuffle()
                }
                Button("Cycle Repeat Mode") {
                    model.cycleRepeat()
                }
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
