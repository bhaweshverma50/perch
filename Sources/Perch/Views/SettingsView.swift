import SwiftUI
import AppKit
import EventKit

/// The ten settings sections, in sidebar order. Each carries its title + SF Symbol.
enum SettingsTab: String, CaseIterable, Identifiable {
    case general, appearance, media, calendar, weather, huds, battery, shelf, shortcuts, advanced, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general:    return "General"
        case .appearance: return "Appearance"
        case .media:      return "Media"
        case .calendar:   return "Calendar"
        case .weather:    return "Weather"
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
        case .weather:    return "cloud.sun"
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
                    SettingsNotchPreview(section: section, settings: settings)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 8)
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
        case .general:    GeneralPanel(settings: settings)
        case .weather:    WeatherPanel(settings: settings)
        case .appearance: AppearancePanel(settings: settings)
        case .media:      MediaPanel(settings: settings)
        case .calendar:   CalendarPanel(settings: settings)
        case .huds:       HUDsPanel(settings: settings)
        case .battery:    BatteryPanel(settings: settings)
        case .shelf:      ShelfPanel(settings: settings)
        case .shortcuts:  ShortcutsPanel(settings: settings)
        case .advanced:   AdvancedPanel(settings: settings)
        case .about:      AboutPanel(settings: settings)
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

    /// Toggle a tab's rail membership (`enabledTabs`).
    private func tabBinding(_ tab: IslandTab) -> Binding<Bool> {
        Binding(
            get: { settings.enabledTabs.contains(tab) },
            set: { on in
                if on { settings.enabledTabs.insert(tab) } else { settings.enabledTabs.remove(tab) }
            }
        )
    }

    var body: some View {
        SettingsGroup("System") {
            ToggleRow("Show menu bar icon", isOn: $settings.showMenuBarIcon)
            ToggleRow("Launch at login", isOn: $settings.launchAtLogin)
            ToggleRow("Show on all displays", soon: true, isOn: $settings.showOnAllDisplays)
            SettingsRow("Preferred display", soon: true) {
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
            .opacity(0.45)
            .disabled(true)
            .allowsHitTesting(false)
            ToggleRow("Automatically switch displays", soon: true, isOn: $settings.autoSwitchDisplays)
        }

        SettingsGroup("Notch sizing") {
            PickerRow("Notch height on notch displays", soon: true, selection: $settings.notchHeightNotch)
            PickerRow("Notch height on non-notch displays", soon: true, selection: $settings.notchHeightNonNotch)
        }

        SettingsGroup("Notch behavior") {
            ToggleRow("Open notch on hover", isOn: $settings.openOnHover)
            SliderRow("Hover delay before opening", value: $settings.hoverDwell, in: 0...3) {
                $0 < 0.05 ? "Instant" : String(format: "%.2gs", $0)
            }
            ToggleRow("Enable haptic feedback", isOn: $settings.hapticsEnabled)
            ToggleRow("Remember last tab", isOn: $settings.rememberLastTab)
        }

        SettingsGroup("Tabs") {
            // Media is the home tab and always present; the rest are opt-in rail icons.
            ToggleRow("Shelf", isOn: tabBinding(.shelf))
            ToggleRow("Clipboard", isOn: tabBinding(.clipboard))
            ToggleRow("Calendar", isOn: tabBinding(.today))
            ToggleRow("Shortcuts", isOn: tabBinding(.shortcuts))
        }

        VStack(alignment: .leading, spacing: 8) {
            SettingsGroup("Gesture control", tag: "Beta") {
                ToggleRow("Enable gestures", soon: true, isOn: $settings.gesturesEnabled)
                ToggleRow("Change media with horizontal swipe", soon: true, isOn: $settings.gestureHorizontalMedia)
                ToggleRow("Two-finger swipe to close", soon: true, isOn: $settings.gestureCloseEnabled)
                PickerRow("Gesture sensitivity", soon: true, selection: $settings.gestureSensitivity)
            }
            NoteText("Swipe up on the notch to close; swipe down to open when hover-to-open is off.")
        }
    }
}

// MARK: - Appearance panel

private struct AppearancePanel: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        SettingsGroup("General") {
            ToggleRow("Always show tabs", soon: true, isOn: $settings.alwaysShowTabs)
            ToggleRow("Show settings icon in notch", isOn: $settings.showSettingsIconInNotch)
        }

        SettingsGroup("Media") {
            ToggleRow("Coloured spectrogram", isOn: $settings.colouredSpectrogram)
            ToggleRow("Player tinting", isOn: $settings.playerTinting)
            ToggleRow("Blur behind album art", isOn: $settings.blurBehindArt)
            // Drives the EQ bars, hull glow, and face from real output levels (read via
            // the Screen-Recording permission Perch already holds — nothing is recorded).
            ToggleRow("Audio-reactive visuals", isOn: $settings.audioReactiveEnabled)
            PickerRow("Slider colour", selection: $settings.sliderColour)
        }

        SettingsGroup("Mirror", tag: "New") {
            ToggleRow("Enable notch mirror", isOn: $settings.mirrorEnabled)
            PickerRow("Mirror shape", selection: $settings.mirrorShape)
            ToggleRow("Cool face animation while idle", isOn: $settings.idleFaceEnabled)
            SettingsRow("Character") {
                Menu {
                    ForEach(Character.builtIns) { c in
                        Button {
                            settings.activeCharacterID = c.id
                        } label: {
                            if c.id == settings.activeCharacterID {
                                Label(c.name, systemImage: "checkmark")
                            } else {
                                Text(c.name)
                            }
                        }
                    }
                } label: {
                    MenuLabel(text: settings.activeCharacter.name)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .tint(Island.accent)
            }
            PickerRow("Eye colour", selection: $settings.idleFaceColor)
            SliderRow("Eye spacing", value: $settings.idleFaceEyeGap, in: 30...90) { "\(Int($0))" }
        }
    }
}

// MARK: - Media panel

private struct MediaPanel: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsGroup("Media source") {
                SettingsRow("Music source") { MenuLabel(text: "Now Playing") }
            }
            NoteText("“Now Playing” reads any media app via the bundled MediaRemote adapter — no extra permission.")
        }

        SettingsGroup("Live activity") {
            ToggleRow("Show music live activity", isOn: $settings.showMusicLiveActivity)
            ToggleRow("Sneak peek on playback change", isOn: $settings.sneakPeekEnabled)
            PickerRow("Sneak peek style", soon: true, selection: $settings.sneakPeekStyle)
            SettingsRow("Media inactivity timeout") {
                Menu {
                    ForEach([1, 2, 3, 5, 10], id: \.self) { n in
                        Button {
                            settings.mediaInactivityTimeout = n
                        } label: {
                            if settings.mediaInactivityTimeout == n {
                                Label("\(n) seconds", systemImage: "checkmark")
                            } else {
                                Text("\(n) seconds")
                            }
                        }
                    }
                } label: {
                    MenuLabel(text: "\(settings.mediaInactivityTimeout) seconds")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .tint(Island.accent)
            }
            PickerRow("Full screen behavior", soon: true, selection: $settings.fullScreenBehavior)
        }

        SettingsGroup("Media controls") {
            NoteText("Drag-to-reorder control layout — coming in a later build step.")
                .padding(14)
        }

        SettingsGroup("Lyrics", tag: "Beta") {
            ToggleRow("Show lyrics below artist", isOn: $settings.showLyrics)
        }
    }
}

// MARK: - Calendar panel

private struct CalendarPanel: View {
    @ObservedObject var settings: AppSettings
    @State private var calendars: [EKCalendar] = []

    var body: some View {
        SettingsGroup("Events") {
            ToggleRow("Show calendar", isOn: $settings.showCalendar)
            ToggleRow("Hide completed reminders", isOn: $settings.hideCompletedReminders)
            ToggleRow("Hide all-day events", isOn: $settings.hideAllDayEvents)
            ToggleRow("Auto-scroll to next event", soon: true, isOn: $settings.autoScrollToNextEvent)
            ToggleRow("Always show full event titles", isOn: $settings.alwaysShowFullEventTitles)
        }

        SettingsGroup("Calendars") {
            if calendars.isEmpty {
                NoteText("Grant Calendar access (in onboarding or System Settings) to choose which calendars appear.")
                    .padding(14)
            } else {
                ForEach(calendars, id: \.calendarIdentifier) { cal in
                    CalendarCheckRow(
                        title: cal.title,
                        color: cal.cgColor.flatMap { Color(cgColor: $0) } ?? Island.accent,
                        isOn: settings.enabledCalendars.contains(cal.calendarIdentifier)
                    ) {
                        if settings.enabledCalendars.contains(cal.calendarIdentifier) {
                            settings.enabledCalendars.remove(cal.calendarIdentifier)
                        } else {
                            settings.enabledCalendars.insert(cal.calendarIdentifier)
                        }
                    }
                }
            }
        }
        .onAppear {
            let store = EKEventStore()
            let cals = EKEventStore.authorizationStatus(for: .event) == .fullAccess ? store.calendars(for: .event) : []
            calendars = cals
            if settings.enabledCalendars.isEmpty && !cals.isEmpty {
                settings.enabledCalendars = Set(cals.map(\.calendarIdentifier))
            }
        }

        SettingsGroup("Reminders") {
            ToggleRow("Reminders", isOn: $settings.remindersEnabled)
        }
    }
}

/// A calendar membership row: a coloured square that fills + checkmarks when enabled,
/// then the calendar title. The whole row toggles membership.
private struct CalendarCheckRow: View {
    let title: String
    let color: Color
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isOn ? color : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(isOn ? color : Island.tertiary, lineWidth: 1.5)
                    )
                    .frame(width: 18, height: 18)
                    .overlay {
                        if isOn {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(Island.primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - HUDs panel

private struct HUDsPanel: View {
    @ObservedObject var settings: AppSettings

    /// One switch driving both HUD-suppression flags together.
    private var replaceSystemHUD: Binding<Bool> {
        Binding(
            get: { settings.suppressVolumeHUD && settings.suppressBrightnessHUD },
            set: { on in
                settings.suppressVolumeHUD = on
                settings.suppressBrightnessHUD = on
            }
        )
    }

    var body: some View {
        SettingsGroup {
            ToggleRow(
                "Replace system HUD",
                subtitle: "Swap the macOS volume, brightness and keyboard-brightness HUDs for Perch's notch design.",
                isOn: replaceSystemHUD
            )
        }

        SettingsGroup("General") {
            PickerRow("Option-key behavior", soon: true, selection: $settings.hudOptionKeyBehavior)
            PickerRow("Progress bar style", soon: true, selection: $settings.hudProgressStyle)
            ToggleRow("Enable glowing effect", isOn: $settings.hudGlow)
            ToggleRow("Tint progress bar with accent", isOn: $settings.hudTintAccent)
        }

        SettingsGroup("Open notch", tag: "Beta") {
            ToggleRow("Show HUD in open notch", isOn: $settings.hudShowInOpenNotch)
            ToggleRow("Show percentage", isOn: $settings.hudOpenNotchPercent)
        }

        SettingsGroup("Closed notch") {
            PickerRow("HUD style", soon: true, selection: $settings.hudClosedStyle)
            ToggleRow("Show percentage", isOn: $settings.hudClosedPercent)
        }
    }
}

// MARK: - Battery panel

private struct BatteryPanel: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        SettingsGroup("General") {
            ToggleRow("Show battery indicator", isOn: $settings.batteryIndicator)
            ToggleRow("Charging & low-battery pills", isOn: $settings.powerStatusNotifications)
        }

        SettingsGroup("Battery information") {
            ToggleRow("Show battery percentage", isOn: $settings.batteryPercentage)
            ToggleRow("Show power status icons", isOn: $settings.powerStatusIcons)
        }
    }
}

// MARK: - Shelf panel

private struct ShelfPanel: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        SettingsGroup("General") {
            ToggleRow("Enable shelf", isOn: $settings.shelfEnabled)
            ToggleRow("Open shelf when items are present", soon: true, isOn: $settings.shelfOpenByDefault)
            ToggleRow("Expanded drag-detection area", soon: true, isOn: $settings.shelfExpandedDragArea)
            ToggleRow("Copy items on drag", soon: true, isOn: $settings.shelfCopyOnDrag)
            ToggleRow("Remove from shelf after dragging", soon: true, isOn: $settings.shelfRemoveAfterDrag)
        }

        VStack(alignment: .leading, spacing: 8) {
            SettingsGroup("Quick share") {
                PickerRow("Quick share service", soon: true, selection: $settings.quickShareService)
            }
            NoteText("Files dropped on the shelf share via this service.")
        }
    }
}

// MARK: - Shortcuts panel

private struct ShortcutsPanel: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        SettingsGroup("Media") {
            KeybindRow(
                title: "Toggle sneak peek",
                subtitle: "Shows the track title and artist under the notch for a few seconds.",
                keys: "⇧⌘H"
            )
        }

        SettingsGroup("Notch") {
            KeybindRow(title: "Toggle notch open", keys: "⌃⌥Space")
        }
    }
}

// MARK: - Advanced panel

private struct AdvancedPanel: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        SettingsGroup("Accent colour") {
            SettingsRow("Accent colour", subtitle: "Match macOS, pick Perch orange, or your own.") {
                Picker("", selection: $settings.accentChoice) {
                    ForEach(AccentChoice.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }

        SettingsGroup("Window appearance") {
            ToggleRow("Enable window shadow", isOn: $settings.windowShadow)
            ToggleRow("Corner radius scaling", soon: true, isOn: $settings.cornerRadiusScaling)
        }

        SettingsGroup("App icon", tag: "Soon") {
            NoteText("Custom app icons are coming soon.")
                .padding(14)
        }

        SettingsGroup("Window behavior") {
            ToggleRow("Extend hover area", isOn: $settings.extendHoverArea)
            ToggleRow("Hide title bar", soon: true, isOn: $settings.hideTitleBar)
            ToggleRow("Show notch on lock screen", soon: true, isOn: $settings.showNotchOnLockScreen)
            ToggleRow("Hide from screen recording", isOn: $settings.hideFromScreenRecording)
        }
    }
}

// MARK: - About panel

private struct AboutPanel: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        SettingsGroup("Version info") {
            SettingsRow("Release name") {
                Text("First Flight").font(.system(size: 13)).foregroundStyle(Island.secondary)
            }
            SettingsRow("Version") {
                Text(AppVersion.current).font(.system(size: 13)).foregroundStyle(Island.secondary)
            }
        }

        SettingsGroup("Software updates") {
            ToggleRow("Automatically check for updates", soon: true, isOn: $settings.autoCheckUpdates)
            ToggleRow("Automatically download updates", soon: true, isOn: $settings.autoDownloadUpdates)
        }

        SettingsGroup {
            Button {
                NSWorkspace.shared.open(URL(string: "https://github.com/bhaweshverma50/perch")!)
            } label: {
                SettingsRow("GitHub") {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Island.tertiary)
                }
            }
            .buttonStyle(.plain)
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
