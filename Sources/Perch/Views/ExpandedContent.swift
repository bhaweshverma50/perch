import SwiftUI

/// Inside of the open island: icon rail flanking the notch cutout on the top row,
/// then the active module's content-hugged body. Tab switches overlap outgoing and
/// incoming bodies in a ZStack (no VStack-sibling squash) and cross-fade on the
/// morph spring's clock.
struct ExpandedIsland: View {
    let geometry: NotchGeometry
    var artworkNS: Namespace.ID
    @EnvironmentObject var state: IslandState

    var body: some View {
        VStack(spacing: IslandMetrics.bodyGap) {
            RailRow(geometry: geometry)
                .frame(height: IslandMetrics.railHeight)
            ZStack(alignment: .top) {
                moduleBody
                    .id(state.tab)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 6)).animation(Motion.tabIn),
                        removal: .opacity.animation(Motion.tabOut)))
                // Volume/brightness feedback while open: the compact HUD pill never
                // renders in the expanded phase, so a transient chip floats just under
                // the notch (where HUD feedback naturally appears) on any key change.
                // Gated off → no HUD feedback at all while the island is open.
                if AppSettings.shared.hudShowInOpenNotch {
                    ExpandedHUDChip(hud: state.hud, brightness: state.brightness)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, IslandMetrics.outerPadH)
            .padding(.bottom, IslandMetrics.outerPadBottom)
        }
        // BEHIND content: the weather sky (gradient + sun/moon + sky clouds) when weather
        // is on; otherwise the media-tab album glow. The host's mask rounds it.
        .background {
            ZStack {
                ExpandedWeatherSky(weather: state.weather, settings: state.settings)
                // Album-art glow still rides the LEFT on the media tab (it's left-origin
                // and fades out to the right), layering its music warmth over the sky.
                if state.tab == .media { AmbientArt(media: state.media) }
            }
        }
        // OVER content: precipitation particles, edge-masked so they're dense at the
        // sides and thin where the content sits. Non-interactive.
        .overlay {
            ExpandedWeatherBackdrop(weather: state.weather, settings: state.settings)
                .mask(WeatherEdgeMask())
        }
        .onAppear {
            if state.tab == .media { state.media.startPolling() }
        }
        .onDisappear {
            state.media.stopPolling()
        }
        .onChange(of: state.tab) { _, tab in
            if tab == .media { state.media.startPolling() } else { state.media.stopPolling() }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private var moduleBody: some View {
        switch state.tab {
        case .shelf: ShelfView()
        case .media: MediaDashboard(geometry: geometry, artworkNS: artworkNS)
        case .clipboard: ClipboardView(history: state.clipboard)
        case .today: TodayView(model: state.today, pomodoro: state.pomodoro)
        case .shortcuts: DoView(model: state.shortcuts)
        case .cam: CamView()
        case .bar: BarView(model: state.menuBar, geometry: geometry)
        }
    }
}

/// The weather SKY behind the island — gradient + sun/moon + sky clouds, coloured by
/// the live (or previewed) condition and the time of day. Nothing unless weather is on
/// and a condition is known.
private struct ExpandedWeatherSky: View {
    @ObservedObject var weather: WeatherModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        if settings.weatherEnabled, let r = resolved {
            WeatherSky(condition: r.0, time: r.1)
        }
    }

    private var resolved: (WeatherCondition, TimeOfDay)? {
        let hour = Calendar.current.component(.hour, from: Date())
        if let forced = settings.weatherPreviewCondition.condition {
            return (forced, TimeOfDay.resolve(isDay: true, hour: hour))
        }
        if let now = weather.current {
            return (now.condition, TimeOfDay.resolve(isDay: now.isDay, hour: hour))
        }
        return nil
    }
}

/// Masks the precipitation overlay so it's dense at the left/right edges and thin in the
/// centre, where the cards + text live — weather "around" the content, not over it.
private struct WeatherEdgeMask: View {
    var body: some View {
        LinearGradient(stops: [
            .init(color: .white, location: 0.0),
            .init(color: .white.opacity(0.16), location: 0.33),
            .init(color: .white.opacity(0.16), location: 0.67),
            .init(color: .white, location: 1.0),
        ], startPoint: .leading, endPoint: .trailing)
    }
}

/// The animated weather backdrop for the open island — observes the weather model +
/// settings so it appears/updates when a reading lands or the animation level changes.
/// Renders nothing unless weather is on, an animation level is picked, and we have a
/// current condition.
private struct ExpandedWeatherBackdrop: View {
    @ObservedObject var weather: WeatherModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        if settings.weatherEnabled, settings.weatherAnimation != .off {
            if let forced = settings.weatherPreviewCondition.effect {
                // Testing override: play a chosen effect even without live data (with a
                // default slant so the angle reads).
                WeatherBackdrop(effect: forced, strength: settings.weatherPreviewCondition.strength,
                                intensity: settings.weatherAnimation.intensity,
                                isDay: true, windKph: 24, windFromDegrees: 250)
            } else if let now = weather.current {
                WeatherBackdrop(effect: now.condition.effect(isDay: now.isDay),
                                strength: now.condition.precipStrength,
                                intensity: settings.weatherAnimation.intensity,
                                isDay: now.isDay, windKph: now.windKph, windFromDegrees: now.windFromDegrees)
            }
        }
    }
}

/// The media tab's expanded "Home" layout: the now-playing module always, plus —
/// when enabled and there's room on this screen — a compact calendar column and a
/// mirror column beside it, hairline-divided. The COLUMN SET and the hull WIDTH come
/// from the same pure decision (`IslandMetrics.mediaDashboard`) the hull math uses,
/// so the composed content always exactly fills the hull (no clip, no dead space).
/// With both gates off this collapses to just `MediaView` at the original 430 hull.
struct MediaDashboard: View {
    let geometry: NotchGeometry
    var artworkNS: Namespace.ID
    @EnvironmentObject var state: IslandState

    var body: some View {
        let dash = IslandMetrics.mediaDashboard(
            screenWidth: geometry.screen.width,
            wantCalendar: state.dashWantsCalendar,
            wantWeather: state.dashWantsWeather,
            wantMirror: state.dashWantsMirror)

        let hasColumn = dash.calendar || dash.weather || dash.mirror
        HStack(spacing: IslandMetrics.dashColumnGap) {
            // Media keeps its full body when solo; shares a fixed slice once a side
            // column joins (widths mirror IslandMetrics.dash* so nothing clips). The
            // shared slice is tight, so it runs dense (smaller art + controls).
            // Media flexes to fill whatever the side columns leave, so any hull-vs-
            // content slack is absorbed HERE (not dumped to the right of the last
            // column as an uneven gap). Side columns stay fixed-width.
            MediaView(media: state.media, lyrics: state.lyrics, artworkNS: artworkNS, dense: hasColumn)
                .frame(maxWidth: .infinity)

            if dash.calendar {
                Divider().overlay(Island.hairline)
                CompactCalendarColumn(model: state.today)
                    .frame(width: IslandMetrics.dashCalendarWidth)
            }
            if dash.weather {
                Divider().overlay(Island.hairline)
                WeatherTile(weather: state.weather)
                    .frame(width: IslandMetrics.dashWeatherWidth)
            }
            if dash.mirror {
                Divider().overlay(Island.hairline)
                // The camera is a PRIVACY surface — it must NOT auto-light on expand.
                // Placeholder by default; tap to go live; collapse reverts it (green
                // dot off). The live CamView owns the session once mounted.
                MirrorColumn()
                    .frame(width: IslandMetrics.dashMirrorWidth)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// The dashboard's mirror tile. The camera is a privacy surface, so it does NOT
/// auto-light when the island opens: a tap-to-mirror placeholder shows by default,
/// and only a tap mounts the live `CamView` (which starts the camera + green dot).
/// Collapsing the island — or leaving the media tab — reverts to the placeholder so
/// the next expand never silently re-lights the camera.
private struct MirrorColumn: View {
    @EnvironmentObject var state: IslandState
    @State private var live = false

    var body: some View {
        // Fill the column edge-to-edge, exactly like the media card and calendar fill
        // theirs — so the spacing around the tile is the SAME uniform column chrome
        // (divider gap on one side, outer pad on the other), never a special-case
        // centering gap. The MirrorClip rounds it to the chosen shape.
        Group {
            if live {
                CamView()
            } else {
                Button { live = true } label: { placeholder }
                    .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: state.phase) { _, phase in
            if phase != .expanded { live = false }
        }
    }

    private var placeholder: some View {
        ZStack {
            Rectangle().fill(Island.surface)
            VStack(spacing: 7) {
                Image(systemName: "web.camera")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(Island.secondary)
                Text("Mirror")
                    .font(Island.caption)
                    .foregroundStyle(Island.tertiary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Same clip as the live mirror, so the placeholder matches the chosen shape.
        .modifier(MirrorClip(shape: state.settings.mirrorShape))
        .contentShape(Rectangle())
        .help("Tap to mirror your camera")
    }
}

/// Module icons live ON the notch row, clustered against the cutout's shoulders —
/// the hardware notch is the anchor, not an obstacle. The central dead zone stays
/// untouchable at every animation frame.
struct RailRow: View {
    let geometry: NotchGeometry
    @EnvironmentObject var state: IslandState

    var body: some View {
        // Tabs grouped at the left edge, utilities (battery + gear) at the right —
        // the notch sits in the flexible gap between them.
        HStack(spacing: 0) {
            railIcons(state.railTabs)
            Spacer(minLength: geometry.contentDeadZoneWidth)
            utilities
        }
        .padding(.horizontal, IslandMetrics.outerPadH)
    }

    private func railIcons(_ tabs: [IslandTab]) -> some View {
        HStack(spacing: 6) {
            ForEach(tabs) { tab in
                RailIcon(tab: tab, isActive: state.tab == tab) {
                    state.selectTab(tab)
                }
            }
        }
    }

    @ViewBuilder private var utilities: some View {
        HStack(spacing: 10) {
            if state.settings.batteryIndicator {
                BatteryRailItem(power: state.power, showPercent: state.settings.batteryPercentage)
            }
            if state.settings.showSettingsIconInNotch {
                Button { state.openSettings?() } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IslandIconStyle())
                .foregroundStyle(.white.opacity(0.55))
                .help("Settings")
                .accessibilityLabel(Text("Open Settings"))
            }
        }
    }
}

/// Persistent battery pill for the rail: a level-filled battery glyph + optional %.
/// Reads the live level from `PowerMonitor`; hidden entirely on batteryless Macs.
struct BatteryRailItem: View {
    @ObservedObject var power: PowerMonitor
    var showPercent: Bool

    var body: some View {
        if let b = power.battery {
            HStack(spacing: 4) {
                Image(systemName: symbol(for: b))
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(b.charging ? Island.charge
                                     : (b.percent <= 10 ? Island.record : .white.opacity(0.7)))
                if showPercent {
                    Text("\(b.percent)%")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .help("\(b.percent)% \(b.charging ? "(charging)" : "")")
        }
    }

    /// SF Symbol battery glyph nearest the level, with the bolt overlay while charging.
    private func symbol(for b: BatteryLevel) -> String {
        if b.charging { return "battery.100percent.bolt" }
        switch b.percent {
        case ...12: return "battery.0percent"
        case ...37: return "battery.25percent"
        case ...62: return "battery.50percent"
        case ...87: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}

/// Transient volume/brightness feedback for the EXPANDED island. The compact HUD pill
/// only renders in the compact phase, so while the island is open this floats the same
/// glyph + level bar in an elevated chip just under the notch, auto-clearing when the
/// monitors drop their event (~1.6s after the last keypress). Reuses HUDPill /
/// BrightnessPill so it reads as the same family as the compact HUD.
struct ExpandedHUDChip: View {
    @ObservedObject var hud: HUDMonitor
    @ObservedObject var brightness: BrightnessController

    var body: some View {
        Group {
            if let level = brightness.event {
                chip(level: level) { BrightnessPill(level: level) }
            } else if let event = hud.event {
                // Mirror the pill's bar: a muted volume reads as 0%.
                chip(level: event.muted ? 0 : event.level) { HUDPill(event: event, device: hud.device) }
            }
        }
        .animation(Motion.pillOut, value: hud.event)
        .animation(Motion.pillOut, value: brightness.event)
    }

    private func chip<C: View>(level: Float, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 8) {
            content()
            // The reused pills only render glyph + bar; the numeric % is opt-in here,
            // a quiet monospaced label trailing the bar so the chip width stays steady.
            if AppSettings.shared.hudOpenNotchPercent {
                Text("\(Int(level * 100))%")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Island.secondary)
            }
        }
        .frame(width: 210)
        .padding(.vertical, 8)
        .padding(.horizontal, AppSettings.shared.hudOpenNotchPercent ? 6 : 0)
        .background(.black.opacity(0.6), in: Capsule())
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
        .padding(.top, 2)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

struct RailIcon: View {
    let tab: IslandTab
    let isActive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: tab.icon)
                    .font(.system(size: 14, weight: .medium))
                Circle()
                    .fill(.white)
                    .frame(width: 3, height: 3)
                    .opacity(isActive ? 1 : 0)
                    .scaleEffect(isActive ? 1 : 0.4)
            }
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandIconStyle())
        .foregroundStyle(isActive ? .white : .white.opacity(0.45))
        .animation(.easeOut(duration: 0.15), value: isActive)
        .help(tab.title)
        .accessibilityLabel(Text(tab.title))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}
