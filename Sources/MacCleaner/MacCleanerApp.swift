import AppKit
import SwiftUI

@main
enum Launcher {
    static func main() {
        // Started by macOS in the background for the hourly free space check.
        if CommandLine.arguments.contains(SpaceWatch.argument) {
            SpaceWatch.check()
        } else {
            MacCleanerApp.main()
        }
    }
}

struct MacCleanerApp: App {
    /// The download page, which always shows the newest version.
    static let website = URL(string: "https://yasiruab.github.io/mac-cleaner/")!

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var scan = ScanModel()
    @StateObject private var cleanup = CleanupModel()
    @StateObject private var apps = AppsModel()
    @StateObject private var growth = GrowthModel()
    @StateObject private var files = FilesModel()
    @StateObject private var log = LogStore()

    var body: some Scene {
        WindowGroup("Whiskling") {
            ContentView()
                .environmentObject(scan)
                .environmentObject(cleanup)
                .environmentObject(apps)
                .environmentObject(growth)
                .environmentObject(files)
                .environmentObject(log)
                .frame(minWidth: 960, minHeight: 620)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { NSWorkspace.shared.open(Self.website) }
            }
            CommandGroup(replacing: .help) {
                Button("Whiskling Website") { NSWorkspace.shared.open(Self.website) }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when run with `swift run` (no .app bundle) so the window comes to the front.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
