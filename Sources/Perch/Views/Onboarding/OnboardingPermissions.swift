import AppKit
import ApplicationServices
import CoreGraphics

/// The two TCC permissions Perch asks for during onboarding, each able to report
/// its granted state and trigger the real macOS prompt. Thin wrappers over the
/// exact APIs already used in `MenuBarItems.swift` — no new permission surface.
enum OnboardingPermission: CaseIterable, Identifiable {
    case accessibility
    case screenRecording

    var id: String {
        switch self {
        case .accessibility: return "accessibility"
        case .screenRecording: return "screenRecording"
        }
    }

    var title: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .screenRecording: return "Screen Recording"
        }
    }

    var symbol: String {
        switch self {
        case .accessibility: return "slider.horizontal.3"
        case .screenRecording: return "menubar.rectangle"
        }
    }

    /// Why Perch needs it, in the user's terms.
    var why: String {
        switch self {
        case .accessibility:
            return "So Perch can show volume and brightness in the notch and open your menu-bar items."
        case .screenRecording:
            return "So Perch can mirror your menu-bar icons into the notch."
        }
    }

    /// A standing caveat shown under the row, if any.
    var note: String? {
        switch self {
        case .accessibility:
            return nil
        case .screenRecording:
            return "macOS 15+ re-confirms this about once a month — that's Apple, not Perch."
        }
    }

    /// Whether the permission is currently granted (no prompt — safe to poll).
    @MainActor var isGranted: Bool {
        switch self {
        case .accessibility:
            return AXIsProcessTrusted()
        case .screenRecording:
            return CGPreflightScreenCaptureAccess()
        }
    }

    /// Fire the real macOS prompt. Accessibility shows the "open System Settings"
    /// sheet; Screen Recording shows the system grant dialog.
    @MainActor func request() {
        switch self {
        case .accessibility:
            _ = AXIsProcessTrustedWithOptions(
                [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        case .screenRecording:
            CGRequestScreenCaptureAccess()
        }
    }
}
