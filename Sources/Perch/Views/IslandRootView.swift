import SwiftUI
import UniformTypeIdentifiers

/// The island itself: a black notch-fused shape that moves through the four phases —
/// idle (invisible, hugs the notch), minimal (glow lip), compact (wings), expanded
/// (rail + module body). Content-hugging: the hull takes only the space its current
/// occupant needs.
struct IslandRootView: View {
    let geometry: NotchGeometry
    // Observed directly (not via state) — nested ObservableObjects don't propagate,
    // and the minimal glow must appear the moment a focus session starts.
    @ObservedObject var pomodoro: PomodoroModel
    @EnvironmentObject var state: IslandState

    private var metrics: IslandMetrics { geometry.metrics }

    private var hullSize: CGSize {
        metrics.hullSize(phase: state.phase, tab: state.tab,
                         shelfCount: state.shelf.count,
                         barItems: state.menuBar.visible.count + state.menuBar.hidden.count)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
            island
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
    }

    private var island: some View {
        let phase = state.phase
        let size = hullSize
        let hullSpring = Animation.spring(response: 0.38, dampingFraction: 0.82)

        return IslandShape(bottomRadius: IslandMetrics.bottomRadius(for: phase),
                           topFlare: phase == .expanded || phase == .compact ? 8 : 0)
            .fill(.black)
            .overlay(alignment: .bottom) {
                // Minimal phase: the focus session's progress line in the glow lip.
                if phase == .minimal && pomodoro.isActive {
                    PomodoroGlowBar(model: pomodoro)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 2)
                }
            }
            .overlay {
                if phase == .expanded {
                    ExpandedIsland(geometry: geometry)
                        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                } else if phase == .compact {
                    CompactNowPlaying(media: state.media, pomodoro: pomodoro,
                                      hud: state.hud, notchWidth: geometry.notchWidth)
                        .transition(.opacity)
                } else if geometry.isSynthetic && phase == .idle {
                    // On notchless displays show a faint capsule hint so the POC is findable.
                    Text("· · ·")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.35))
                }
            }
            // Detach from whatever's behind only when floating over content.
            .shadow(color: .black.opacity(phase == .expanded ? 0.35 : 0), radius: 18, y: 8)
            .frame(width: size.width, height: size.height)
            // Report the LIVE animated frame — the click-through hit rect tracks the
            // springing shape instead of snapping to the destination size.
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear { state.hullFrameChanged?(geo.frame(in: .global)) }
                        .onChange(of: geo.frame(in: .global)) { _, f in
                            state.hullFrameChanged?(f)
                        }
                }
            )
            .contentShape(Rectangle())
            .animation(hullSpring, value: size)
            .animation(hullSpring, value: phase)
            .onHover { state.hoverChanged(inside: $0) }
            // Quick click on the collapsed notch expands right away (the hover dwell
            // yields to pressed buttons, so clicks need their own path).
            .simultaneousGesture(
                TapGesture().onEnded { state.expand() },
                including: state.phase == .expanded ? .subviews : .all
            )
            // Long-press the notch → Bar (the menu-bar mirror is a secondary surface,
            // not a rail tab). Masked off while expanded so module buttons stay snappy.
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.35).onEnded { _ in
                    state.expand(showing: .bar)
                },
                including: state.phase == .expanded ? .subviews : .all
            )
            // Dragging a file onto the COLLAPSED notch springs it open onto the shelf.
            .onDrop(of: [UTType.fileURL], delegate: NotchDropDelegate(state: state))
    }
}

/// Notch-fused hull: square top that meets the bezel, concave "shoulders" flaring
/// outward at the top (the island grows OUT of the bezel, it doesn't hang below it),
/// rounded bottom corners. Radius and flare animate with the hull spring.
struct IslandShape: Shape {
    var bottomRadius: CGFloat
    var topFlare: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomRadius, topFlare) }
        set { bottomRadius = newValue.first; topFlare = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let f = min(topFlare, rect.width / 4)
        let r = min(bottomRadius, (rect.height - f) / 2)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        // Right shoulder: scoop from the full-width top edge into the body side.
        p.addQuadCurve(to: CGPoint(x: rect.maxX - f, y: rect.minY + f),
                       control: CGPoint(x: rect.maxX - f, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - f, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - f - r, y: rect.maxY),
                       control: CGPoint(x: rect.maxX - f, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + f + r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX + f, y: rect.maxY - r),
                       control: CGPoint(x: rect.minX + f, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + f, y: rect.minY + f))
        // Left shoulder.
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY),
                       control: CGPoint(x: rect.minX + f, y: rect.minY))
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

/// Accepts file drops; hovering a drag over the island expands it onto the shelf.
struct NotchDropDelegate: DropDelegate {
    let state: IslandState

    func dropEntered(info: DropInfo) {
        Task { @MainActor in
            state.expand(showing: .shelf)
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
