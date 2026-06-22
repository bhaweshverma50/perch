import AppKit
import Combine
import SwiftUI

/// Perch — a Dynamic-Island-style notch companion for macOS.
/// Hover the notch (or the synthetic pill on notchless displays) to expand.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowController: IslandWindowController?
    private var statusItem: NSStatusItem?
    private var hotKey: HotKey?
    private let settingsWindow = SettingsWindowController()
    private let state = IslandState()
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)   // no Dock icon — lives in the notch
        buildIsland()
        syncClipboardPolling(AppSettings.shared.clipboardEnabled)
        AppSettings.shared.$clipboardEnabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] on in self?.syncClipboardPolling(on) }
            .store(in: &bag)
        makeStatusItem()
        hotKey = HotKey { [weak self] in
            Task { @MainActor in self?.state.toggleIsland() }
        }
    }

    /// (Re)create the island window — at launch and whenever the screen layout
    /// changes in a way that moves the notch (clamshell, monitor plug/unplug).
    private func buildIsland() {
        windowController?.teardown()
        let controller = IslandWindowController(state: state)
        controller.onScreenChange = { [weak self] in self?.buildIsland() }
        windowController = controller
    }

    private func syncClipboardPolling(_ enabled: Bool) {
        if enabled {
            state.clipboard.startPolling()
        } else {
            state.clipboard.stopPolling()
            state.clipboard.clear()
        }
    }

    /// Tiny escape hatch: a status item with Toggle / Settings / Quit (the island
    /// itself has no chrome).
    private func makeStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "capsule.fill",
                                     accessibilityDescription: "Perch")
        let menu = NSMenu()
        let toggle = NSMenuItem(title: "Toggle Island", action: #selector(toggleIsland), keyEquivalent: "t")
        toggle.target = self
        menu.addItem(toggle)
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Perch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        item.menu = menu
        statusItem = item
    }

    @objc private func toggleIsland() {
        state.toggleIsland()
    }

    @objc private func openSettings() {
        settingsWindow.show()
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
