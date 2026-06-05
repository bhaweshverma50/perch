import SwiftUI

/// Inside of the open island: glance strip on top, icon tabs, then the active module.
struct ExpandedContent: View {
    let geometry: NotchGeometry
    @EnvironmentObject var state: IslandState

    var body: some View {
        VStack(spacing: 10) {
            GlanceStrip(stats: state.stats, deadZoneWidth: geometry.contentDeadZoneWidth)
            HStack(spacing: 6) {
                ForEach(IslandTab.allCases) { tab in
                    TabChip(tab: tab, isActive: state.tab == tab) {
                        state.tab = tab
                    }
                }
            }
            Group {
                switch state.tab {
                case .shelf: ShelfView()
                case .media: MediaView(media: state.media)
                case .pomodoro: PomodoroView(model: state.pomodoro)
                case .clipboard: ClipboardView(history: state.clipboard)
                case .bar: BarView(model: state.menuBar, geometry: geometry)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.top, 14)
        .padding([.horizontal, .bottom], 16)
        .onAppear {
            state.stats.startSampling()
            if state.tab == .media { state.media.startPolling() }
        }
        .onDisappear {
            state.stats.stopSampling()
            state.media.stopPolling()
        }
        .onChange(of: state.tab) { _, tab in
            if tab == .media { state.media.startPolling() } else { state.media.stopPolling() }
        }
        .preferredColorScheme(.dark)
    }
}

struct TabChip: View {
    let tab: IslandTab
    let isActive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(tab.title, systemImage: tab.icon)
                .font(.system(size: 10.5, weight: .semibold))
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(isActive ? Color.white.opacity(0.16) : .clear,
                            in: Capsule())
                .foregroundStyle(isActive ? .white : .white.opacity(0.55))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Glance strip (always visible when open)

struct GlanceStrip: View {
    @ObservedObject var stats: SystemStats
    /// Width of the top-center strip the hardware notch physically occludes. Content
    /// flanks it Dynamic-Island-style — anything inside is invisible to the user even
    /// though screenshots happily render it.
    var deadZoneWidth: CGFloat = 0

    var body: some View {
        // Clock and battery already live in the menu bar — only show what macOS
        // doesn't: live CPU and RAM, flanking the cutout Dynamic-Island-style.
        HStack(spacing: 0) {
            GlanceCell(icon: "cpu", value: stats.cpuUsage.formatted(.percent.precision(.fractionLength(0))), tint: .white)
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity, alignment: .trailing)

            Color.clear.frame(width: deadZoneWidth, height: 1)   // ← hardware notch lives here

            GlanceCell(icon: "memorychip", value: String(format: "%.1fG", stats.ramUsedGB), tint: .white)
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(.white)
    }
}

struct GlanceCell: View {
    let icon: String
    let value: String
    let tint: Color
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 11))
            Text(value)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .foregroundStyle(tint.opacity(tint == .white ? 0.8 : 1))
    }
}
