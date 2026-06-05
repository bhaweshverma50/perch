import SwiftUI
import UniformTypeIdentifiers

/// The island itself: a black notch-hugging shape that springs into a panel on hover.
/// The window is top-anchored, so the shape grows downward/outward like Dynamic Island.
struct IslandRootView: View {
    let geometry: NotchGeometry
    // Observed directly (not via state) — nested ObservableObjects don't propagate,
    // and the collapsed shape must grow its lip the moment the glow starts.
    @ObservedObject var pomodoro: PomodoroModel
    @EnvironmentObject var state: IslandState

    /// Idle: exactly the hardware notch (invisible behind the bezel, never over
    /// windows). Glowing: plus the lip so the progress bar has visible pixels.
    private var collapsedSize: CGSize {
        pomodoro.isActive ? geometry.glowRect.size : geometry.collapsedRect.size
    }
    private var expandedSize: CGSize { NotchGeometry.expandedSize }

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
            island
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
    }

    private var island: some View {
        let expanded = state.isExpanded
        let size = expanded ? expandedSize : collapsedSize

        return ZStack(alignment: .top) {
            IslandShape(bottomRadius: expanded ? 22 : 9)
                .fill(.black)
                .overlay(alignment: .bottom) {
                    // Collapsed pomodoro glow: a progress line peeking under the notch.
                    if !expanded && pomodoro.isActive {
                        PomodoroGlowBar(model: pomodoro)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 2)
                    }
                }
                .overlay {
                    if expanded {
                        ExpandedContent(geometry: geometry)
                            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                    } else if geometry.isSynthetic {
                        // On notchless displays show a faint capsule hint so the POC is findable.
                        Text("· · ·")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.35))
                    }
                }
        }
        .frame(width: size.width, height: size.height)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: expanded)
        .onHover { inside in
            if inside { state.expand() } else { state.scheduleCollapse() }
        }
        // Dragging a file onto the COLLAPSED notch springs it open onto the shelf.
        .onDrop(of: [UTType.fileURL], delegate: NotchDropDelegate(state: state))
    }
}

/// Rounded only at the bottom — the top edge fuses with the physical bezel.
struct IslandShape: Shape {
    var bottomRadius: CGFloat
    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let r = min(bottomRadius, rect.height / 2)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY),
                       control: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r),
                       control: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

struct PomodoroGlowBar: View {
    @ObservedObject var model: PomodoroModel
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))
                Capsule()
                    .fill(model.isRunning ? Color.orange : Color.gray)
                    .frame(width: max(3, geo.size.width * model.progress))
            }
        }
        .frame(height: 3)
    }
}

/// Accepts file drops; hovering a drag over the island expands it.
struct NotchDropDelegate: DropDelegate {
    let state: IslandState

    func dropEntered(info: DropInfo) {
        Task { @MainActor in
            state.expand()
            state.tab = .shelf
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        let providers = info.itemProviders(for: [UTType.fileURL])
        guard !providers.isEmpty else { return false }
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    state.addToShelf([url])
                }
            }
        }
        return true
    }
}
