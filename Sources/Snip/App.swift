import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Started as a bare executable from a terminal: become a regular app and come to the front.
        NSApp.setActivationPolicy(.regular)
        bringToFront()
        // The SwiftUI window may not exist yet at launch; try again once it does.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.bringToFront() }
    }

    /// macOS 14+ ignores self-activation of apps not started by Finder or the Dock,
    /// so also order the window to the front explicitly.
    private func bringToFront() {
        NSApp.activate()
        for window in NSApp.windows where window.canBecomeMain {
            window.orderFrontRegardless()
            window.makeKey()
        }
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
    @State private var store = Store(cwd: launchURL)

    var body: some Scene {
        Window("Snip", id: "main") {
            ContentView()
                .environment(store)
        }
        .defaultSize(width: 980, height: 540)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Install Command Line Tool…") { installCommand() }
            }
            CommandGroup(after: .toolbar) {
                Button("Fetch and Reload") { store.load(fetch: true) }
                    .keyboardShortcut("r")
            }
        }
    }
}
