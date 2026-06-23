import SwiftUI
import AppKit

/// The ten settings sections, in sidebar order. Each carries its title + SF Symbol.
enum SettingsTab: String, CaseIterable, Identifiable {
    case general, appearance, media, calendar, huds, battery, shelf, shortcuts, advanced, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general:    return "General"
        case .appearance: return "Appearance"
        case .media:      return "Media"
        case .calendar:   return "Calendar"
        case .huds:       return "HUDs"
        case .battery:    return "Battery"
        case .shelf:      return "Shelf"
        case .shortcuts:  return "Shortcuts"
        case .advanced:   return "Advanced"
        case .about:      return "About"
        }
    }

    var symbol: String {
        switch self {
        case .general:    return "gearshape"
        case .appearance: return "eye"
        case .media:      return "play.circle"
        case .calendar:   return "calendar"
        // `gauge.medium` is Ventura+; fall back to `gauge` on anything older.
        case .huds:       return NSImage(systemSymbolName: "gauge.medium", accessibilityDescription: nil) != nil ? "gauge.medium" : "gauge"
        case .battery:    return "battery.100"
        case .shelf:      return "tray.full"
        case .shortcuts:  return "keyboard"
        case .advanced:   return "slider.horizontal.3"
        case .about:      return "info.circle"
        }
    }
}

/// Perch's settings app: a dark sidebar + detail shell inside a real NSWindow. The
/// detail pane swaps panels per selected section; General is built out here, the
/// rest land in later chunks.
struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @State private var section: SettingsTab = .general

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            detail
        }
        .frame(width: 900, height: 600)
        .background(Color.black)
        .preferredColorScheme(.dark)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsTab.allCases) { tab in
                SidebarRow(tab: tab, isSelected: tab == section) {
                    section = tab
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.top, 18)
        .padding(.bottom, 12)
        .frame(width: 216, alignment: .leading)
        .frame(maxHeight: .infinity)
        .background(Color.white.opacity(0.05))
        .overlay(alignment: .trailing) {
            Rectangle().fill(Island.hairline).frame(width: 1)
        }
    }

    // MARK: - Detail

    private var detail: some View {
        VStack(spacing: 0) {
            // Header: section title + Quit app button.
            HStack {
                Text(section.title)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(Island.primary)
                Spacer()
                Button { NSApp.terminate(nil) } label: {
                    Text("Quit app")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(Island.secondary)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 20)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    panel
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.03))
    }

    @ViewBuilder
    private var panel: some View {
        switch section {
        case .general: GeneralPanel(settings: settings)
        default:
            SettingsGroup {
                NoteText("Coming in the next build step.")
                    .padding(14)
            }
        }
    }
}

// MARK: - Sidebar row

private struct SidebarRow: View {
    let tab: SettingsTab
    let isSelected: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 18)
                Text(tab.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                Spacer(minLength: 0)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 10)
            .frame(height: 34)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .animation(.easeOut(duration: 0.12), value: isSelected)
    }

    private var foreground: Color {
        if isSelected { return Color(white: 0.08) }
        return hovering ? Island.primary : Island.secondary
    }

    @ViewBuilder
    private var background: some View {
        if isSelected {
            Island.accent
        } else if hovering {
            Color.white.opacity(0.06)
        } else {
            Color.clear
        }
    }
}

// MARK: - General panel

private struct GeneralPanel: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        SettingsGroup("System") {
            ToggleRow("Show menu bar icon", isOn: $settings.showMenuBarIcon)
            ToggleRow("Launch at login", isOn: $settings.launchAtLogin)
            ToggleRow("Show on all displays", isOn: $settings.showOnAllDisplays)
            SettingsRow("Preferred display") {
                Menu {
                    Button {
                        settings.preferredDisplay = ""
                    } label: {
                        if settings.preferredDisplay.isEmpty {
                            Label("Automatic", systemImage: "checkmark")
                        } else {
                            Text("Automatic")
                        }
                    }
                    Divider()
                    ForEach(NSScreen.screens.map(\.localizedName), id: \.self) { name in
                        Button {
                            settings.preferredDisplay = name
                        } label: {
                            if settings.preferredDisplay == name {
                                Label(name, systemImage: "checkmark")
                            } else {
                                Text(name)
                            }
                        }
                    }
                } label: {
                    MenuLabel(text: settings.preferredDisplay.isEmpty ? "Automatic" : settings.preferredDisplay)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .tint(Island.accent)
            }
            ToggleRow("Automatically switch displays", isOn: $settings.autoSwitchDisplays)
        }

        SettingsGroup("Notch sizing") {
            PickerRow("Notch height on notch displays", selection: $settings.notchHeightNotch)
            PickerRow("Notch height on non-notch displays", selection: $settings.notchHeightNonNotch)
        }

        SettingsGroup("Notch behavior") {
            ToggleRow("Open notch on hover", isOn: $settings.openOnHover)
            SliderRow("Hover delay", value: $settings.hoverDwell, in: 0...0.4) { String(format: "%.2fs", $0) }
            ToggleRow("Enable haptic feedback", isOn: $settings.hapticsEnabled)
            ToggleRow("Remember last tab", isOn: $settings.rememberLastTab)
        }

        VStack(alignment: .leading, spacing: 8) {
            SettingsGroup("Gesture control", tag: "Beta") {
                ToggleRow("Enable gestures", isOn: $settings.gesturesEnabled)
                ToggleRow("Change media with horizontal swipe", isOn: $settings.gestureHorizontalMedia)
                ToggleRow("Two-finger swipe to close", isOn: $settings.gestureCloseEnabled)
                PickerRow("Gesture sensitivity", selection: $settings.gestureSensitivity)
            }
            NoteText("Swipe up on the notch to close; swipe down to open when hover-to-open is off.")
        }
    }
}

/// Window plumbing for an accessory-activation app: a titled window we bring forward
/// ourselves (there's no Dock icon to click). Hosts the dark sidebar settings app.
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?

    func show() {
        if window == nil {
            let view = SettingsView(settings: AppSettings.shared)
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "Perch Settings"
            w.styleMask = [.titled, .closable, .resizable]
            w.setContentSize(NSSize(width: 900, height: 600))
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
