import AppKit
import SwiftUI

/// Window plumbing for the onboarding flow, mirroring `SettingsWindowController`:
/// a plain titled window we bring forward ourselves (an accessory-activation app
/// has no Dock icon to click). The window auto-closes itself when the SwiftUI
/// content calls back (finish / skip).
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    /// Fired when the window closes by any route (button or red traffic light), so
    /// the app can run the WhatsNew check afterward without double-popping.
    var onClose: (() -> Void)?

    func show() {
        if window == nil {
            let view = OnboardingView(settings: AppSettings.shared) { [weak self] in
                self?.window?.close()
            }
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "Welcome to Perch"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
        onClose = nil   // one-shot: a re-run from the menu sets it again
    }
}
