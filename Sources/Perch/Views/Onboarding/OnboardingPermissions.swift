import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import EventKit

/// The TCC permissions Perch asks for during onboarding, each able to report its
/// granted state and trigger the real macOS prompt. Thin wrappers over the exact
/// APIs already used elsewhere in the app — no new permission surface.
enum OnboardingPermission: CaseIterable, Identifiable {
    case accessibility
    case screenRecording
    case camera
    case calendar
    case reminders

    var id: String {
        switch self {
        case .accessibility: return "accessibility"
        case .screenRecording: return "screenRecording"
        case .camera: return "camera"
        case .calendar: return "calendar"
        case .reminders: return "reminders"
        }
    }

    var title: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .screenRecording: return "Screen Recording"
        case .camera: return "Camera"
        case .calendar: return "Calendar"
        case .reminders: return "Reminders"
        }
    }

    var symbol: String {
        switch self {
        case .accessibility: return "slider.horizontal.3"
        case .screenRecording: return "menubar.rectangle"
        case .camera: return "camera.fill"
        case .calendar: return "calendar"
        case .reminders: return "checklist"
        }
    }

    /// Why Perch needs it, in the user's terms.
    var why: String {
        switch self {
        case .accessibility:
            return "So Perch can show volume and brightness in the notch and open your menu-bar items."
        case .screenRecording:
            return "So Perch can mirror your menu-bar icons into the notch."
        case .camera:
            return "So Perch can show a mirror in the notch — a quick look at yourself before a call."
        case .calendar:
            return "So Perch can show your next events right under the notch."
        case .reminders:
            return "So Perch can show your to-dos alongside your events."
        }
    }

    /// A standing caveat shown under the row, if any.
    var note: String? {
        switch self {
        case .accessibility:
            return nil
        case .screenRecording:
            return "macOS 15+ re-confirms this about once a month — that's Apple, not Perch."
        case .camera:
            return "The camera runs only while the mirror is open. Nothing is recorded or saved."
        case .calendar:
            return nil
        case .reminders:
            return nil
        }
    }

    /// Whether the permission is currently granted (no prompt — safe to poll).
    @MainActor var isGranted: Bool {
        switch self {
        case .accessibility:
            return AXIsProcessTrusted()
        case .screenRecording:
            return CGPreflightScreenCaptureAccess()
        case .camera:
            return AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        case .calendar:
            return EKEventStore.authorizationStatus(for: .event) == .fullAccess
        case .reminders:
            return EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        }
    }

    /// Fire the real macOS prompt. Accessibility shows the "open System Settings"
    /// sheet; the others show the system grant dialog.
    @MainActor func request() {
        switch self {
        case .accessibility:
            _ = AXIsProcessTrustedWithOptions(
                [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        case .screenRecording:
            CGRequestScreenCaptureAccess()
        case .camera:
            AVCaptureDevice.requestAccess(for: .video) { _ in }
        case .calendar:
            // EKEventStore must outlive the async callback — capture it.
            let store = EKEventStore()
            store.requestFullAccessToEvents { _, _ in }
        case .reminders:
            let store = EKEventStore()
            store.requestFullAccessToReminders { _, _ in }
        }
    }
}
