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
        case .media: MediaView(media: state.media, artworkNS: artworkNS)
        case .clipboard: ClipboardView(history: state.clipboard)
        case .today: TodayView(model: state.today, pomodoro: state.pomodoro)
        case .shortcuts: DoView(model: state.shortcuts)
        case .cam: CamView()
        case .bar: BarView(model: state.menuBar, geometry: geometry)
        }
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
