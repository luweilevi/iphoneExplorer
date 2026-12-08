import SwiftUI

@main
struct iPhoneExplorerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var viewModel = ExplorerViewModel()

    var body: some Scene {
        WindowGroup("iPhone Explorer") {
            ContentView()
                .environmentObject(viewModel)
                .frame(minWidth: 900, minHeight: 560)
        }
    }
}

/// Lets the app show a normal window and menu bar even when launched with `swift run`.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        DragStaging.clean()
        OpenStaging.clean()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        DragStaging.clean()
        OpenStaging.clean()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
