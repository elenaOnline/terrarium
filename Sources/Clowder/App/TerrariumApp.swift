import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

struct TerrariumApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AgentStore()

    init() { TerrariumFonts.registerAll() }

    var body: some Scene {
        WindowGroup(id: "board") {
            BoardView()
                .environmentObject(store)
                .task { store.start() }
                .frame(minWidth: 520, minHeight: 460)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1120, height: 780)

        MenuBarExtra {
            TerrariumMenuBar()
                .environmentObject(store)
                .task { store.start() }
        } label: {
            // A compact terrarium glyph + the live running count (per the mock's "glyph + count").
            Image(systemName: "leaf.fill")
            Text("\(store.terrarium.runningCount)")
        }
        .menuBarExtraStyle(.window)
    }
}
