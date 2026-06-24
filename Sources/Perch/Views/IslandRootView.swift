import SwiftUI
import UniformTypeIdentifiers

/// The island itself: a black notch-fused shape that moves through the four phases —
/// idle (invisible, hugs the notch), minimal (glow lip), compact (wings), expanded
/// (rail + module body). Content-hugging: the hull takes only the space its current
/// occupant needs.
///
/// Choreography (audit-critical): content is laid out at its DESTINATION size and
/// masked by the springing hull — text never reflows mid-spring. The hull leads,
/// content follows on a short delay. Phase springs come from `Motion` (open bounces
/// slightly, close is critically damped — never overshoot at the bezel). All phase /
/// tab changes run inside `withAnimation` transactions issued by IslandState, so
/// the hull carries NO `.animation(value:)` modifiers of its own.
struct IslandRootView: View {
    let geometry: NotchGeometry
    // Observed directly (not via state) — nested ObservableObjects don't propagate,
    // and the minimal glow must appear the moment a focus session starts.
    @ObservedObject var pomodoro: PomodoroModel
    @EnvironmentObject var state: IslandState
    @Namespace private var islandNS

    private var metrics: IslandMetrics { geometry.metrics }

    /// Idle, with the face on, on a real notch — the one state where the visible hull
    /// is the chin-with-eyes. In it, expansion is moved OFF the hull (the face is the
    /// chin) and onto the notch strip alone, so poking the face never opens the island.
    private var isIdleFace: Bool {
        state.phase == .idle && state.settings.idleFaceEnabled && !geometry.isSynthetic
    }

    private func hull(for phase: IslandPhase) -> CGSize {
        metrics.hullSize(phase: phase, tab: state.tab,
                         shelfCount: state.shelf.count,
                         barItems: state.menuBar.visible.count + state.menuBar.hidden.count,
                         mediaActive: state.mediaPresent,
                         todayCount: state.today.events.count,
                         clipsEmpty: state.clipboard.items.isEmpty,
                         dashCalendar: state.dashWantsCalendar,
                         dashMirror: state.dashWantsMirror,
                         idleFace: state.settings.idleFaceEnabled,
                         compactSlot: state.compactNeedsSlot,
                         screenWidth: geometry.screen.width)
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
        let size = hull(for: phase)
        let radius = IslandMetrics.bottomRadius(for: phase)
        let flare: CGFloat = phase == .expanded || phase == .compact ? 8 : 0
        let shape = IslandShape(bottomRadius: radius, topFlare: flare)
        // Bare idle is invisible (no hairline). The idle-face chin needs its edge
        // defined against the wallpaper, so the hairline returns the moment the
        // face is on — same as every non-idle phase.
        let showHairline = phase != .idle || state.settings.idleFaceEnabled

        return ZStack(alignment: .top) {
            // The springing hull. The hairline edge skips the top: the hull fuses
            // with the bezel, but its sides and bottom need definition against
            // dark wallpapers (shadow alone vanishes there).
            shape
                .fill(.black)
                .overlay(
                    EdgeHairline(bottomRadius: radius, topFlare: flare)
                        .stroke(Island.hairline, lineWidth: 1)
                        .opacity(showHairline ? 1 : 0)
                )
                .frame(width: size.width, height: size.height)
                // Shadow tracks elevation continuously instead of popping in.
                .shadow(color: .black.opacity(shadowOpacity(for: phase)),
                        radius: phase == .expanded ? 18 : 8, y: phase == .expanded ? 8 : 3)
                // Report the LIVE animated frame — the click-through hit rect tracks
                // the springing shape instead of snapping to the destination size.
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { state.hullFrameChanged?(geo.frame(in: .global)) }
                            .onChange(of: geo.frame(in: .global)) { _, f in
                                state.hullFrameChanged?(f)
                            }
                    }
                )

            // Content layer: destination-size boxes, masked by the same springing
            // shape. The `.transaction` strips ambient animation so the boxes SNAP
            // to their destination while the mask glides — explicit transition /
            // value animations inside still run.
            contentLayer
                .transaction { $0.animation = nil }
                .mask(alignment: .top) {
                    IslandShape(bottomRadius: radius, topFlare: flare)
                        .frame(width: size.width, height: size.height)
                }

            // Idle-face only: expansion lives on the NOTCH strip (the occluded top of
            // the hull), NOT the chin. Reach up to the notch to open; the chin below
            // is the face's own playground (handled inside IdleFace). This sits last
            // so it owns hovers/taps over the top strip; the eye row is below it.
            if isIdleFace {
                // Sized to the notch strip ONLY (top of the hull) and top-pinned by
                // the ZStack — so it never covers the chin/eyes below it.
                Color.clear
                    .frame(width: size.width, height: geometry.notchHeight)
                    .contentShape(Rectangle())
                    .onHover { state.hoverChanged(inside: $0) }
                    .simultaneousGesture(TapGesture().onEnded { state.expand() })
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.35).onEnded { _ in
                            state.expand(showing: .bar)
                        })
            }
        }
        .contentShape(Rectangle())
        // The whole-hull hover/expand path is for every state EXCEPT the idle face —
        // there the notch strip (above) owns it so the face stays pokable.
        .onHover { if !isIdleFace { state.hoverChanged(inside: $0) } }
        // Quick click on the collapsed notch expands right away (the hover dwell
        // yields to pressed buttons, so clicks need their own path). Masked to
        // subviews while expanded (buttons win) AND in idle-face (strip/eyes win).
        .simultaneousGesture(
            TapGesture().onEnded { state.expand() },
            including: isIdleFace || state.phase == .expanded ? .subviews : .all
        )
        // Long-press the notch → Bar (the menu-bar mirror is a secondary surface,
        // not a rail tab). Masked off while expanded so module buttons stay snappy.
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.35).onEnded { _ in
                state.expand(showing: .bar)
            },
            including: isIdleFace || state.phase == .expanded ? .subviews : .all
        )
        // Dragging a file onto the COLLAPSED notch springs it open onto the shelf.
        .onDrop(of: [UTType.fileURL], delegate: NotchDropDelegate(state: state))
    }

    @ViewBuilder private var contentLayer: some View {
        let phase = state.phase
        if phase == .expanded {
            ExpandedIsland(geometry: geometry, artworkNS: islandNS)
                .frame(width: hull(for: .expanded).width,
                       height: hull(for: .expanded).height, alignment: .top)
                .transition(.asymmetric(
                    insertion: .opacity.animation(Motion.contentIn),
                    removal: .opacity.animation(Motion.contentOut)))
        } else if phase == .compact {
            CompactNowPlaying(media: state.media, pomodoro: pomodoro,
                              hud: state.hud, brightness: state.brightness,
                              power: state.power,
                              avActivity: state.avActivity,
                              notchWidth: geometry.notchWidth,
                              mediaPresent: state.mediaPresent,
                              sneaking: state.sneaking,
                              artworkNS: islandNS)
                .frame(width: hull(for: .compact).width,
                       height: hull(for: .compact).height, alignment: .top)
                .transition(.opacity.animation(Motion.contentIn))
        } else if phase == .minimal {
            MinimalLip(pomodoro: pomodoro, avActivity: state.avActivity)
                .frame(width: hull(for: .minimal).width,
                       height: hull(for: .minimal).height, alignment: .bottom)
                .transition(.opacity.animation(Motion.contentIn))
        } else if state.settings.idleFaceEnabled {
            // Truly idle and nothing else going on: the little blinking face. Built
            // only when the setting is on (gated here, not inside the view).
            IdleFace(notchCenter: idleFaceCenter, lipHeight: IslandMetrics.idleFaceLip)
                .frame(width: hull(for: .idle).width,
                       height: hull(for: .idle).height)
        } else if geometry.isSynthetic {
            // On notchless displays a faint grabber marks the synthetic pill.
            Capsule()
                .fill(.white.opacity(0.28))
                .frame(width: 36, height: 3)
                .frame(width: hull(for: .idle).width,
                       height: hull(for: .idle).height)
        }
    }

    /// The notch center in global (bottom-left-origin) screen coords — the anchor
    /// the idle face's eyes glance away from, in the same space as
    /// `NSEvent.mouseLocation`.
    private var idleFaceCenter: CGPoint {
        CGPoint(x: geometry.screen.midX,
                y: geometry.screen.maxY - geometry.notchHeight / 2)
    }

    private func shadowOpacity(for phase: IslandPhase) -> Double {
        switch phase {
        case .idle: return 0
        case .minimal: return 0.12
        case .compact: return 0.20
        case .expanded: return 0.35
        }
    }
}

/// Notch-fused hull: square top that meets the bezel, concave "shoulders" flaring
/// outward at the top (the island grows OUT of the bezel, it doesn't hang below it),
/// continuous-curvature bottom corners (cubic smoothing — the hardware notch's own
/// corner language, not flat quadratics). Radius and flare animate with the spring.
struct IslandShape: Shape {
    var bottomRadius: CGFloat
    var topFlare: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomRadius, topFlare) }
        set { bottomRadius = newValue.first; topFlare = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        Self.hullPath(in: rect, bottomRadius: bottomRadius, topFlare: topFlare, withTop: true)
    }

    /// Shared path builder. `withTop: false` omits the top edge + shoulder scoops —
    /// that variant strokes the visible silhouette without drawing a seam where the
    /// hull meets the bezel.
    static func hullPath(in rect: CGRect, bottomRadius: CGFloat, topFlare: CGFloat,
                         withTop: Bool) -> Path {
        let f = min(topFlare, rect.width / 4)
        let r = min(bottomRadius, (rect.height - f) / 2)
        // Continuous-corner smoothing: the cubic's controls sit 45% of the radius
        // from the corner, easing curvature in/out (close to Apple's squircle).
        let k = r * 0.45
        var p = Path()
        if withTop {
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            // Right shoulder: scoop from the full-width top edge into the body side.
            p.addQuadCurve(to: CGPoint(x: rect.maxX - f, y: rect.minY + f),
                           control: CGPoint(x: rect.maxX - f, y: rect.minY))
        } else {
            p.move(to: CGPoint(x: rect.maxX - f, y: rect.minY + f))
        }
        p.addLine(to: CGPoint(x: rect.maxX - f, y: rect.maxY - r))
        p.addCurve(to: CGPoint(x: rect.maxX - f - r, y: rect.maxY),
                   control1: CGPoint(x: rect.maxX - f, y: rect.maxY - k),
                   control2: CGPoint(x: rect.maxX - f - r + k, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + f + r, y: rect.maxY))
        p.addCurve(to: CGPoint(x: rect.minX + f, y: rect.maxY - r),
                   control1: CGPoint(x: rect.minX + f + r - k, y: rect.maxY),
                   control2: CGPoint(x: rect.minX + f, y: rect.maxY - k))
        p.addLine(to: CGPoint(x: rect.minX + f, y: rect.minY + f))
        if withTop {
            // Left shoulder.
            p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY),
                           control: CGPoint(x: rect.minX + f, y: rect.minY))
            p.closeSubpath()
        }
        return p
    }
}

/// The hull silhouette minus the bezel seam — sides and bottom only.
struct EdgeHairline: Shape {
    var bottomRadius: CGFloat
    var topFlare: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomRadius, topFlare) }
        set { bottomRadius = newValue.first; topFlare = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        IslandShape.hullPath(in: rect.insetBy(dx: 0.5, dy: 0).offsetBy(dx: 0, dy: -0.5),
                             bottomRadius: bottomRadius, topFlare: topFlare, withTop: false)
    }
}

/// Minimal phase: background activity peeking out of the lip below the notch —
/// the focus session's progress line, and/or the mic/cam privacy dots.
struct MinimalLip: View {
    @ObservedObject var pomodoro: PomodoroModel
    @ObservedObject var avActivity: AVActivityMonitor

    var body: some View {
        HStack(spacing: 6) {
            if pomodoro.isActive {
                PomodoroGlowBar(model: pomodoro)
            }
            if avActivity.micActive || avActivity.camActive {
                PrivacyDots(mic: avActivity.micActive, cam: avActivity.camActive)
            }
        }
        .padding(.horizontal, 14)
        // The badge hangs just past the bezel; a hair of bottom breathing room keeps
        // it from kissing the lip's rounded edge, centered under the notch.
        .padding(.bottom, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
}

/// The system privacy indicators, mirrored: orange mic = some app holds the
/// microphone, green camera = some app holds the camera. Honest "you're in a
/// call / on air" signal — rendered as a compact tinted capsule (one badge, both
/// glyphs when both are live) so it reads as a deliberate chip, not a stray dot.
struct PrivacyDots: View {
    let mic: Bool
    let cam: Bool

    var body: some View {
        HStack(spacing: 4) {
            if mic {
                Image(systemName: "mic.fill").foregroundStyle(Island.focus)
            }
            if cam {
                Image(systemName: "video.fill").foregroundStyle(Island.camera)
            }
        }
        .font(Island.micro)
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(tint.opacity(0.15), in: Capsule())
        .overlay(Capsule().stroke(tint.opacity(0.30), lineWidth: 0.5))
        .accessibilityLabel(Text([mic ? "Microphone in use" : nil,
                                  cam ? "Camera in use" : nil]
            .compactMap { $0 }.joined(separator: ", ")))
    }

    /// Both live → a neutral white wash so neither accent dominates the tint;
    /// single source → that source's accent.
    private var tint: Color {
        if mic && cam { return Island.primary }
        return mic ? Island.focus : Island.camera
    }
}

struct PomodoroGlowBar: View {
    @ObservedObject var model: PomodoroModel
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))
                Capsule()
                    .fill(model.isRunning ? Island.focus : Color.gray)
                    .frame(width: max(3, geo.size.width * model.progress))
                    .animation(.linear(duration: 0.5), value: model.progress)
                    .shadow(color: Island.focus.opacity(model.isRunning ? 0.5 : 0), radius: 3)
            }
        }
        .frame(height: 3)
    }
}

/// Accepts file drops; hovering a drag over the island expands it onto the shelf.
/// `dropExited` schedules the collapse hover can't (pointer events don't fire
/// during drag sessions) — an aborted drag must not wedge the island open.
struct NotchDropDelegate: DropDelegate {
    let state: IslandState

    func dropEntered(info: DropInfo) {
        Task { @MainActor in
            state.cancelCollapse()
            state.expand(showing: .shelf)
        }
    }

    func dropExited(info: DropInfo) {
        Task { @MainActor in
            state.scheduleCollapse(after: 0.5)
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
