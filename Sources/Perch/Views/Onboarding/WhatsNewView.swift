import AppKit
import SwiftUI

/// A small "what's new" note shown once after an app upgrade. Highlights are a
/// simple in-code list for now. Draws from `Island` tokens to match the app.
struct WhatsNewView: View {
    @ObservedObject var settings: AppSettings
    let onDismiss: () -> Void

    private struct Highlight: Identifiable {
        let id = UUID()
        let symbol: String
        let text: String
    }

    /// Recent highlights — edit on each release alongside `AppVersion.fallback`.
    private let highlights: [Highlight] = [
        .init(symbol: "cloud.sun.fill", text: "Live weather with animated conditions"),
        .init(symbol: "waveform", text: "Visuals that react to what's playing"),
        .init(symbol: "face.smiling", text: "A little face that lives in the notch"),
        .init(symbol: "calendar", text: "A full month calendar & agenda"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(Island.focus)
                Text("What's new in Perch")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Island.primary)
                Text("Version \(AppVersion.current)")
                    .font(Island.caption)
                    .foregroundStyle(Island.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 24)
            .padding(.bottom, 18)

            VStack(alignment: .leading, spacing: 12) {
                ForEach(highlights) { h in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: h.symbol)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Island.focus)
                            .frame(width: 22, height: 22)
                        Text(h.text)
                            .font(Island.body)
                            .foregroundStyle(Island.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(.horizontal, 22)

            Spacer(minLength: 18)

            Button(action: dismiss) {
                Text("Got it")
                    .font(Island.title(.semibold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 32)
                    .background(Island.focus, in: Capsule())
            }
            .buttonStyle(IslandIconStyle())
            .padding(.horizontal, 22)
            .padding(.bottom, 20)
        }
        .frame(width: 380, height: 380)
        .background(Color.black)
        .preferredColorScheme(.dark)
    }

    private func dismiss() {
        settings.lastSeenVersion = AppVersion.current
        onDismiss()
    }
}

/// Window plumbing for the WhatsNew note — same accessory-window pattern as
/// `SettingsWindowController` / `OnboardingWindowController`.
@MainActor
final class WhatsNewWindowController {
    private var window: NSWindow?

    func show() {
        if window == nil {
            let view = WhatsNewView(settings: AppSettings.shared) { [weak self] in
                self?.window?.close()
            }
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "What's New"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
