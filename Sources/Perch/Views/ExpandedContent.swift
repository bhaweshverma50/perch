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
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, IslandMetrics.outerPadH)
            .padding(.bottom, IslandMetrics.outerPadBottom)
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
            wantMirror: state.dashWantsMirror)

        let hasColumn = dash.calendar || dash.mirror
        HStack(spacing: IslandMetrics.dashColumnGap) {
            // Media keeps its full body when solo; shares a fixed slice once a side
            // column joins (widths mirror IslandMetrics.dash* so nothing clips). The
            // shared slice is tight, so it runs dense (smaller art + controls).
            MediaView(media: state.media, artworkNS: artworkNS,
                      artSize: hasColumn ? 60 : 72, dense: hasColumn)
                .frame(maxWidth: hasColumn ? IslandMetrics.dashMediaWidth : .infinity)

            if dash.calendar {
                Divider().overlay(Island.hairline)
                CompactCalendarColumn(model: state.today)
                    .frame(width: IslandMetrics.dashCalendarWidth)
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
        Group {
            if live {
                CamView()
            } else {
                Button { live = true } label: { placeholder }
                    .buttonStyle(.plain)
            }
        }
        .onChange(of: state.phase) { _, phase in
            if phase != .expanded { live = false }
        }
    }

    private var placeholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Island.surface)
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
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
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
        let tabs = state.railTabs
        let split = (tabs.count + 1) / 2
        HStack(spacing: 0) {
            railIcons(Array(tabs.prefix(split)))
                .frame(maxWidth: .infinity, alignment: .trailing)
            Color.clear.frame(width: geometry.contentDeadZoneWidth, height: 1)   // ← hardware notch
            railIcons(Array(tabs.suffix(from: split)))
                .frame(maxWidth: .infinity, alignment: .leading)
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
}

struct RailIcon: View {
    let tab: IslandTab
    let isActive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: tab.icon)
                    .font(.system(size: 15, weight: .semibold))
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
