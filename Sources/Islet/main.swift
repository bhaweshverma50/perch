import AppKit
import SwiftUI

/// Islet — a proof-of-concept Dynamic-Island-style notch companion for macOS.
/// Hover the notch (or the synthetic pill on notchless displays) to expand.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowController: IslandWindowController?
    private var statusItem: NSStatusItem?
    private let state = IslandState()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)   // no Dock icon — lives in the notch
        windowController = IslandWindowController(state: state)
        state.clipboard.startPolling()
        makeStatusItem()
    }

    /// Tiny escape hatch: a status item with Quit (the island itself has no chrome).
    private func makeStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "capsule.fill",
                                     accessibilityDescription: "Islet")
        let menu = NSMenu()
        let toggle = NSMenuItem(title: "Toggle Island", action: #selector(toggleIsland), keyEquivalent: "t")
        toggle.target = self
        menu.addItem(toggle)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Islet", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        item.menu = menu
        statusItem = item
    }

    @objc private func toggleIsland() {
        state.toggleIsland()
    }

    func applicationWillTerminate(_ notification: Notification) {
        // The MediaRemote perl stream is a long-lived child — without this it
        // would outlive the app as an orphan.
        state.media.shutdown()
    }
}

// Top-level code in main.swift is nonisolated; the delegate is MainActor. We ARE on the
// main thread here, so assumeIsolated is correct (and crashes loudly if that ever changes).
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
