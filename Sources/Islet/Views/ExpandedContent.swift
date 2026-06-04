import SwiftUI

/// Inside of the open island: glance strip on top, icon tabs, then the active module.
struct ExpandedContent: View {
    @EnvironmentObject var state: IslandState

    var body: some View {
        VStack(spacing: 10) {
            GlanceStrip(stats: state.stats)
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
    @State private var now = Date()
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(now, format: .dateTime.hour().minute())
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(now, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
            Spacer()
            if let pct = stats.batteryPercent {
                GlanceCell(icon: stats.isCharging ? "battery.100.bolt" : "battery.75",
                           value: "\(pct)%",
                           tint: pct <= 20 ? .red : (stats.isCharging ? .green : .white))
            }
            GlanceCell(icon: "cpu", value: stats.cpuUsage.formatted(.percent.precision(.fractionLength(0))), tint: .white)
            GlanceCell(icon: "memorychip", value: String(format: "%.1fG", stats.ramUsedGB), tint: .white)
        }
        .foregroundStyle(.white)
        .onReceive(clock) { now = $0 }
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
