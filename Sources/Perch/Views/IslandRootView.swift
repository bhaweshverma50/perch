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
                         dashWeather: state.dashWantsWeather,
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
            // dark wallpapers (shadow alone vanishes there). Extracted into its own
            // view that observes `state.audio` directly — nested `@Published`s don't
            // propagate through `state`, so the ambient accent glow needs its own
            // observation to pulse with the live level.
            IslandHull(shape: shape, radius: radius, flare: flare,
                       showHairline: showHairline, size: size,
                       shadowColor: .black.opacity(shadowOpacity(for: phase)),
                       shadowRadius: phase == .expanded ? 18 : 8,
                       shadowY: phase == .expanded ? 8 : 3,
                       glowEligible: phase != .idle || isIdleFace,
                       media: state.media, audio: state.audio,
                       onFrameChange: { state.hullFrameChanged?($0) })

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
                    .onHover { hoverChanged(inside: $0) }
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
        .onHover { if !isIdleFace { hoverChanged(inside: $0) } }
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
                    insertion: .opacity.animation(Motion.expandIn),
                    removal: .opacity.animation(Motion.expandOut)))
        } else if phase == .compact {
            CompactNowPlaying(media: state.media, pomodoro: pomodoro,
                              hud: state.hud, brightness: state.brightness,
                              power: state.power, audio: state.audio,
                              notchWidth: geometry.notchWidth,
                              mediaPresent: state.mediaPresent,
                              sneaking: state.sneaking,
                              artworkNS: islandNS)
                .frame(width: hull(for: .compact).width,
                       height: hull(for: .compact).height, alignment: .top)
                .transition(.opacity.animation(Motion.contentIn))
        } else if phase == .minimal {
            MinimalLip(pomodoro: pomodoro)
                .frame(width: hull(for: .minimal).width,
                       height: hull(for: .minimal).height, alignment: .bottom)
                .transition(.opacity.animation(Motion.contentIn))
        } else if state.settings.idleFaceEnabled {
            // Truly idle and nothing else going on: the little blinking face. Built
            // only when the setting is on (gated here, not inside the view).
            IdleFace(notchCenter: idleFaceCenter, lipHeight: IslandMetrics.idleFaceLip,
                     media: state.media, av: state.av, audio: state.audio,
                     faceEvent: state.faceEvent)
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

    /// Hover routing that honors `openOnHover`. When off, hovering the notch must
    /// not expand the island (it opens by click/swipe/hotkey instead) — but an
    /// already-open island must still collapse when the pointer leaves, and moving
    /// ONTO it must still cancel a pending collapse. So entry only cancels the
    /// collapse grace; exit follows the normal collapse-on-leave path.
    private func hoverChanged(inside: Bool) {
        if !state.settings.openOnHover {
            if inside { state.cancelCollapse() } else { state.hoverChanged(inside: false) }
            return
        }
        state.hoverChanged(inside: inside)
    }

    private func shadowOpacity(for phase: IslandPhase) -> Double {
        // Drop shadow disabled in Settings → no elevation glow in any phase.
        guard state.settings.windowShadow else { return 0 }
        switch phase {
        case .idle: return 0
        case .minimal: return 0.12
        case .compact: return 0.20
        case .expanded: return 0.35
        }
    }
}

/// The black hull plus its hairline, elevation shadow, and an OPTIONAL ambient accent
/// glow that breathes with live audio. Split out from `IslandRootView` so it can hold
/// `@ObservedObject var audio` — the monitor is nested inside `IslandState`, whose
/// `@Published` changes don't propagate the inner ones, so the root view can't see the
/// level change. Observing the monitor here lets the glow pulse without rebuilding the
/// whole island. The glow is tasteful and ambient (a small accent shadow, not a strobe);
/// it appears only while music plays with live audio, on a visible phase, and never under
/// Reduce Motion (held at zero). `hasLiveAudio == false` ⇒ level is 0 ⇒ no glow.
private struct IslandHull: View {
    let shape: IslandShape
    let radius: CGFloat
    let flare: CGFloat
    let showHairline: Bool
    let size: CGSize
    let shadowColor: Color
    let shadowRadius: CGFloat
    let shadowY: CGFloat
    /// True on phases where a glow makes sense (anything visible — not bare idle).
    let glowEligible: Bool
    @ObservedObject var media: MediaBridge
    @ObservedObject var audio: AudioLevelMonitor
    let onFrameChange: (CGRect) -> Void

    /// Ambient glow magnitudes (taste): a faint always-on floor (0.12) lifted up to
    /// +0.30 by the level, with a 5→13pt radius swell. Small range so it reads as the
    /// hull quietly breathing with the music, never a flashing halo.
    private var glowActive: Bool {
        !Motion.reduceMotion && glowEligible && media.isPlaying && audio.hasLiveAudio
    }
    private var glowLevel: CGFloat { glowActive ? CGFloat(audio.level) : 0 }
    /// Match the album-art ambience (falls back to the accent when there's no art /
    /// no extracted colour) so the glow reads as the cover, not a fixed hue.
    private var glowColor: Color { media.artworkTint.map(Color.init(nsColor:)) ?? Island.accent }

    var body: some View {
        shape
            .fill(.black)
            .overlay(
                EdgeHairline(bottomRadius: radius, topFlare: flare)
                    .stroke(Island.hairline, lineWidth: 1)
                    .opacity(showHairline ? 1 : 0)
            )
            .frame(width: size.width, height: size.height)
            // Shadow tracks elevation continuously instead of popping in.
            .shadow(color: shadowColor, radius: shadowRadius, y: shadowY)
            // Ambient album-art glow — breathes with the live level (zero when inactive,
            // so non-music / sim-fallback / Reduce Motion add nothing).
            .shadow(color: glowColor.opacity(glowActive ? 0.14 + glowLevel * 0.34 : 0),
                    radius: glowActive ? 5 + glowLevel * 9 : 0)
            // Report the LIVE animated frame — the click-through hit rect tracks
            // the springing shape instead of snapping to the destination size.
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear { onFrameChange(geo.frame(in: .global)) }
                        .onChange(of: geo.frame(in: .global)) { _, f in
                            onFrameChange(f)
                        }
                }
            )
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

/// Minimal phase: background activity peeking out of the lip below the notch — the
/// focus session's progress line. (Mic/cam privacy markers were removed.)
struct MinimalLip: View {
    @ObservedObject var pomodoro: PomodoroModel

    var body: some View {
        HStack(spacing: 6) {
            if pomodoro.isActive {
                PomodoroGlowBar(model: pomodoro)
            }
        }
        .padding(.horizontal, 14)
        // The badge hangs just past the bezel; a hair of bottom breathing room keeps
        // it from kissing the lip's rounded edge, centered under the notch.
        .padding(.bottom, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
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
