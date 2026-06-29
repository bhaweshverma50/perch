import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

/// Perch — a Dynamic-Island-style notch companion for macOS.
/// Hover the notch (or the synthetic pill on notchless displays) to expand.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowController: IslandWindowController?
    private var petController: PetController?
    private var statusItem: NSStatusItem?
    private var hotKey: HotKey?
    private var settingsHotKey: HotKey?
    private let settingsWindow = SettingsWindowController()
    private let onboardingWindow = OnboardingWindowController()
    private let whatsNewWindow = WhatsNewWindowController()
    private let state = IslandState()
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)   // no Dock icon — lives in the notch
        state.openSettings = { [weak self] in self?.openSettings() }
        buildIsland()
        syncClipboardPolling(AppSettings.shared.clipboardEnabled)
        AppSettings.shared.$clipboardEnabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] on in self?.syncClipboardPolling(on) }
            .store(in: &bag)
        makeStatusItem()
        // Show/hide the menu-bar item per the setting. Hiding it only removes the
        // status item — the app keeps running and the notch stays put.
        AppSettings.shared.$showMenuBarIcon
            .receive(on: DispatchQueue.main)
            .sink { [weak self] show in self?.statusItem?.isVisible = show }
            .store(in: &bag)
        // Toggling the roaming pet builds/tears down its window (dropFirst: buildIsland
        // already created it on launch).
        AppSettings.shared.$petEnabled
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.buildPet() }
            .store(in: &bag)
        hotKey = HotKey { [weak self] in
            Task { @MainActor in self?.state.toggleIsland() }
        }
        // ⌃⌥, opens Settings — a reliable path when the menu-bar item is hidden behind
        // the notch (a full menu bar pushes accessory items into the truncated overflow).
        settingsHotKey = HotKey(keyCode: UInt32(kVK_ANSI_Comma), id: 2) { [weak self] in
            Task { @MainActor in self?.openSettings() }
        }
        presentLaunchSurfaces()
    }

    /// First-run onboarding takes precedence; only once the user has onboarded do we
    /// run the WhatsNew check — so the two never double-pop on a fresh install.
    private func presentLaunchSurfaces() {
        if !AppSettings.shared.didOnboard {
            onboardingWindow.onClose = { [weak self] in self?.maybeShowWhatsNew() }
            onboardingWindow.show()
        } else {
            maybeShowWhatsNew()
        }
    }

    private func maybeShowWhatsNew() {
        guard AppVersion.shouldShowWhatsNew(current: AppVersion.current,
                                            lastSeen: AppSettings.shared.lastSeenVersion) else { return }
        whatsNewWindow.show()
    }

    /// (Re)create the island window — at launch and whenever the screen layout
    /// changes in a way that moves the notch (clamshell, monitor plug/unplug).
    private func buildIsland() {
        windowController?.teardown()
        let controller = IslandWindowController(state: state)
        controller.onScreenChange = { [weak self] in self?.buildIsland() }
        windowController = controller
        buildPet()   // rebuilds on the same fresh geometry whenever the island does
    }

    /// (Re)create the roaming pet overlay. No-op (and torn down) when the setting is
    /// off or sprites are missing — the pet is a separate window from the island.
    private func buildPet() {
        petController?.teardown()
        petController = nil
        guard AppSettings.shared.petEnabled, let geometry = windowController?.geometry else { return }
        petController = PetController(geometry: geometry, state: state)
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
        let welcome = NSMenuItem(title: "Welcome to Perch…", action: #selector(openOnboarding), keyEquivalent: "")
        welcome.target = self
        menu.addItem(welcome)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Perch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        item.menu = menu
        item.isVisible = AppSettings.shared.showMenuBarIcon
        statusItem = item
    }

    @objc private func toggleIsland() {
        state.toggleIsland()
    }

    @objc private func openSettings() {
        settingsWindow.show()
    }

    /// Re-run onboarding on demand (testing / a returning user who wants the tour).
    /// We don't chain WhatsNew off a manual re-run — that's launch-only.
    @objc private func openOnboarding() {
        onboardingWindow.onClose = nil
        onboardingWindow.show()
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
