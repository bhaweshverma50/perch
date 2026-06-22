import SwiftUI
import AppKit

/// The island's escape hatch from hardcoded behavior: which modules ride the rail,
/// how eager the hover is, and the privacy/power toggles. Shown from the status item.
struct SettingsView: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section("Modules") {
                ForEach(AppSettings.railOrder) { tab in
                    Toggle(isOn: binding(for: tab)) {
                        Label(tab.title, systemImage: tab.icon)
                    }
                }
                Text("Bar (the menu-bar mirror) stays a right-click away — it isn't a tab.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Behavior") {
                LabeledContent("Hover to open") {
                    Slider(value: $settings.hoverDwell, in: 0...0.4, step: 0.02) {
                        Text("Hover delay")
                    } minimumValueLabel: {
                        Text("fast").font(.caption2)
                    } maximumValueLabel: {
                        Text("calm").font(.caption2)
                    }
                    .frame(width: 180)
                }
                Toggle("Haptic feedback", isOn: $settings.hapticsEnabled)
                Toggle("Launch at login", isOn: $settings.launchAtLogin)
                Text("⌃⌥Space toggles the island from anywhere.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Awareness") {
                Toggle("Charging & low-battery pills", isOn: $settings.chargeEventsEnabled)
                Toggle("Mic / camera in-use dots", isOn: $settings.privacyDotsEnabled)
                Toggle("Show volume in the notch (hide system HUD)", isOn: $settings.suppressVolumeHUD)
                Toggle("Show brightness in the notch (hide system HUD)", isOn: $settings.suppressBrightnessHUD)
                Toggle("Clipboard history", isOn: $settings.clipboardEnabled)
                Text("Concealed clipboard content (password managers) is never recorded.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 380, height: 460)
    }

    private func binding(for tab: IslandTab) -> Binding<Bool> {
        Binding(
            get: { settings.enabledTabs.contains(tab) },
            set: { on in
                if on { settings.enabledTabs.insert(tab) } else { settings.enabledTabs.remove(tab) }
            }
        )
    }
}

/// Window plumbing for an accessory-activation app: a plain titled window that we
/// bring forward ourselves (there's no Dock icon to click).
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?

    func show() {
        if window == nil {
            let view = SettingsView(settings: AppSettings.shared)
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "Perch Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
