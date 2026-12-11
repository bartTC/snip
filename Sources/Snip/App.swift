import AppKit
import SwiftUI

/// One window per process, for the repository Snip was started with.
@MainActor let sharedStore = Store(cwd: launchURL)

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        // The window is made here rather than by a SwiftUI Window scene: SwiftUI only creates
        // its window once the app is active, and an app started from a terminal often isn't,
        // so the window only appeared after clicking the Dock icon.
        let host = NSHostingController(rootView: ContentView().environment(sharedStore))
        host.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .unified
        // Open on the Space you're working in (e.g. next to a full-screen terminal),
        // not on whichever Space the app was last used on.
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.setContentSize(NSSize(width: 980, height: 540))
        if !window.setFrameUsingName("main") { window.center() }
        window.setFrameAutosaveName("main")
        self.window = window
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApp.activate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window?.makeKeyAndOrderFront(nil)
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@MainActor
func installCommand() {
    let alert = NSAlert()
    do {
        alert.messageText = "Command line tool installed"
        alert.informativeText = try CommandInstaller.install()
    } catch {
        alert.alertStyle = .warning
        alert.messageText = "Couldn't install the command line tool"
        alert.informativeText = error.localizedDescription
    }
    alert.runModal()
}

struct SnipApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // Only here for the menu commands; the window comes from AppDelegate.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {}
                CommandGroup(after: .appInfo) {
                    Button("Install Command Line Tool…") { installCommand() }
                }
                CommandGroup(after: .toolbar) {
                    Button("Fetch and Reload") { sharedStore.load(fetch: true) }
                        .keyboardShortcut("r")
                }
            }
    }
}
