import AppKit
import Combine
import SwiftUI

/// Borderless, non-activating panel that floats over the notch / menu-bar area.
/// Sized per island phase; while expanded it pre-grows ONCE to the max hull so
/// module-to-module morphs never resize the window (panel resizes rebuild tracking
/// areas → spurious mouseExited storms).
final class IslandPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        isMovable = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        acceptsMouseMovedEvents = true
        // Above the menu bar, never animated by the system.
        animationBehavior = .none
    }

    // A non-activating borderless panel still needs to receive key for text-free
    // interactions; never steal focus from the frontmost app though.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // We place this window by hand, centered on the notch. AppKit otherwise "helps" by
    // nudging a top-anchored / near-edge window back onto the screen, which shifts the
    // pre-grown expanded panel sideways and throws the hull off the notch centre. Pin
    // our own frame — the transparent gutter living past the screen edge is harmless
    // (it's click-through), an off-centre island is not.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Click-through honesty: the pre-grown panel is mostly transparent margin — clicks
/// outside the island hull must fall through to the menu bar / desktop beneath.
/// Flipped so its coordinates match SwiftUI's window space (top-left origin) and the
/// live animated hull frame can be used directly.
final class HullHitTestView: NSView {
    /// Island hull in this view's (flipped) coordinates. Driven by the LIVE SwiftUI
    /// frame, so the hit rect tracks the springing shape frame-by-frame instead of
    /// snapping to the destination while pixels are still transparent.
    var hullRect: CGRect = .zero

    /// Extra slack added around the hull when matching pointer hits — `extendHoverArea`
    /// grows it so the notch is easier to trigger. The collapse guard widens to match.
    var extraHitInset: CGFloat = 0

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // `point` arrives in the superview's coordinate space.
        let p = convert(point, from: superview)
        guard hullRect.insetBy(dx: -2 - extraHitInset, dy: -2 - extraHitInset).contains(p) else { return nil }
        return super.hitTest(point)
    }
}

@MainActor
final class IslandWindowController {
    let panel: IslandPanel
    let geometry: NotchGeometry
    private let state: IslandState
    private let container = HullHitTestView()
    private static let hoverSlack: CGFloat = 12

    private var metrics: IslandMetrics { geometry.metrics }

    /// The hull the island currently wants — phase- and content-dependent.
    private var currentHullSize: CGSize {
        metrics.hullSize(phase: state.phase, tab: state.tab,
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

    /// One panel size that covers EVERY resting phase (idle-face chin, compact + its
    /// sneak/pill slot, minimal). Resting transitions reuse it, so idle↔compact↔sneak
    /// never resize the window — only the SwiftUI hull springs inside it. Expanded still
    /// pre-grows to maxPanelRect. The hit rect (hullRect) tracks the real hull, so the
    /// transparent margin stays click-through.
    private var restingPanelRect: CGRect {
        let idle = metrics.hullSize(phase: .idle, tab: state.tab,
                                    idleFace: state.settings.idleFaceEnabled)
        let compact = metrics.hullSize(phase: .compact, tab: .media, mediaActive: true,
                                       compactSlot: true, screenWidth: geometry.screen.width)
        let hull = CGSize(width: max(idle.width, compact.width),
                          height: max(idle.height, compact.height))
        let g = NotchGeometry.panelGutter / 2
        var r = geometry.panelRect(forHull: hull)
        r.origin.x -= g
        r.origin.y -= g
        r.size.width += 2 * g
        r.size.height += g
        return r
    }

    /// Wired by the app delegate: displays changed in a way that moves the notch —
    /// tear this controller down and build a fresh one on the new geometry.
    var onScreenChange: (() -> Void)?

    init(state: IslandState) {
        self.state = state
        let screen = NotchGeometry.preferredScreen()
        self.geometry = screen.map(NotchGeometry.detect(for:))
            ?? NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1440, height: 900),
                             notchWidth: 220, notchHeight: 24, isSynthetic: true)

        panel = IslandPanel(contentRect: geometry.collapsedRect)
        let root = IslandRootView(geometry: geometry, pomodoro: state.pomodoro)
            .environmentObject(state)
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: geometry.collapsedRect.size)
        hosting.autoresizingMask = [.width, .height]
        container.frame = hosting.frame
        container.addSubview(hosting)
        panel.contentView = container

        // Excluded from screen capture/recording when the user opts in; otherwise the
        // default read-only sharing. Updated live when the user toggles the setting.
        panel.sharingType = state.settings.hideFromScreenRecording ? .none : .readOnly
        state.settings.$hideFromScreenRecording
            .receive(on: DispatchQueue.main)
            .sink { [weak self] hide in self?.panel.sharingType = hide ? .none : .readOnly }
            .store(in: &bag)

        // `extendHoverArea`: a modest expansion of the pointer detection region so the
        // notch is easier to trigger. Drives both the panel's hit test and the collapse
        // guard below so hover-enter and the "still inside" check stay consistent.
        container.extraHitInset = state.settings.extendHoverArea ? Self.hoverSlack : 0
        state.settings.$extendHoverArea
            .receive(on: DispatchQueue.main)
            .sink { [weak self] on in self?.container.extraHitInset = on ? Self.hoverSlack : 0 }
            .store(in: &bag)

        // Ground truth for the collapse guard: global pointer vs the island HULL —
        // not the panel frame, which is pre-grown far beyond the visible island.
        state.isPointerInside = { [weak self] in
            guard let self else { return false }
            let hoverSlack = self.state.settings.extendHoverArea ? Self.hoverSlack : 0
            return self.hullGlobalRect().insetBy(dx: -2 - hoverSlack, dy: -2 - hoverSlack).contains(NSEvent.mouseLocation)
        }

        state.onPhaseChange = { [weak self] phase in self?.resizePanel(for: phase) }

        // The LIVE animated hull frame (SwiftUI window coords == our flipped
        // container coords) drives the hit rect — it follows the spring exactly,
        // covering open, module morphs, and collapse without model-target snapping.
        state.hullFrameChanged = { [weak self] frame in
            self?.container.hullRect = frame
        }

        // Pre-grow to the resting panel up front so the idle-face chin isn't clipped
        // by the tiny collapsed rect, and the first resting transition doesn't resize.
        resizePanel(for: state.phase)
        syncHullRect()
        panel.orderFrontRegardless()

        // Right-click the COLLAPSED island (or the rail row while open) → Bar.
        // Module content keeps its right-clicks — swallowing them killed every
        // .contextMenu (shelf items were unremovable).
        rightClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown]) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            if self.state.phase != .expanded {
                self.state.expand(showing: .bar)
                return nil
            }
            let fromTop = self.panel.frame.height - event.locationInWindow.y
            if fromTop <= IslandMetrics.railHeight + 4 {
                self.state.expand(showing: .bar)
                return nil
            }
            return event
        }

        // Displays come and go (clamshell, monitor plug/unplug); the notch moves
        // with them. Debounced — reconfiguration fires in bursts.
        ncTokens.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenParametersChanged() }
        })

        // Lock-screen presence (verified spike): the shielding level survives the
        // lock screen when the panel may show without login. Elevate on lock so
        // the compact wings / focus glow stay visible; restore on unlock. The
        // island is display-only while locked (state gates expansion).
        panel.canBecomeVisibleWithoutLogin = true
        let dnc = DistributedNotificationCenter.default()
        dncTokens.append(dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setLocked(true) }
        })
        dncTokens.append(dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setLocked(false) }
        })
        // Launched while already locked? The notification has long since fired.
        if Self.sessionIsLocked() { setLocked(true) }

        // Trackpad swipes: scroll-down on the collapsed notch opens the island;
        // on the RAIL ROW of the open island, horizontal swipes cycle modules and
        // scroll-up collapses. Body-area scrolls pass through untouched so the
        // modules' own ScrollViews (Shelf, Clips, Bar, Do) keep working.
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            return self.handleScroll(event) ? nil : event
        }
    }

    private var rightClickMonitor: Any?
    private var scrollMonitor: Any?
    private var lockWatchdog: Timer?
    private var screenChangeWork: DispatchWorkItem?
    private var ncTokens: [NSObjectProtocol] = []
    private var dncTokens: [NSObjectProtocol] = []
    private var bag = Set<AnyCancellable>()

    /// Rebuild on the new screen layout if the detected geometry no longer matches
    /// ours — a moved/grown screen leaves the panel stranded at stale coordinates.
    private func screenParametersChanged() {
        screenChangeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let fresh = NotchGeometry.preferredScreen().map(NotchGeometry.detect(for:))
            if fresh != self.geometry { self.onScreenChange?() }
        }
        screenChangeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Release everything with process-global reach (event monitors, observers,
    /// timers) and close the panel — the app delegate builds a successor.
    func teardown() {
        if let rightClickMonitor { NSEvent.removeMonitor(rightClickMonitor) }
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        rightClickMonitor = nil
        scrollMonitor = nil
        lockWatchdog?.invalidate()
        lockWatchdog = nil
        screenChangeWork?.cancel()
        ncTokens.forEach(NotificationCenter.default.removeObserver)
        dncTokens.forEach(DistributedNotificationCenter.default().removeObserver)
        ncTokens = []
        dncTokens = []
        bag.removeAll()
        state.isPointerInside = nil
        state.onPhaseChange = nil
        state.hullFrameChanged = nil
        panel.close()
    }

    private func setLocked(_ locked: Bool) {
        state.screenLocked(locked)
        panel.level = locked
            ? NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
            : .statusBar
        lockWatchdog?.invalidate()
        lockWatchdog = nil
        if locked {
            // The lock notifications are undocumented — a dropped unlock would
            // strand the panel ABOVE everything (dialogs, screenshots) forever.
            // While elevated, periodically re-check ground truth.
            lockWatchdog = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if !Self.sessionIsLocked() { self.setLocked(false) }
                }
            }
        }
    }

    private static func sessionIsLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (dict["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }
    private var swipeX = SwipeAccumulator(threshold: 50)
    private var swipeY = SwipeAccumulator(threshold: 60)
    /// One step per physical gesture: a single flick emits dozens of deltas plus a
    /// momentum tail — without the latch one swipe jumped several modules.
    private var swipeLatched = false
    private var lastScrollAt: TimeInterval = 0

    /// Returns true when the event was consumed as a swipe gesture.
    ///
    /// Swipes work across the whole island EXCEPT where the active module needs
    /// the gesture for its own scrolling (Shelf/Bar scroll horizontally; Clips,
    /// Do and Bar scroll vertically) — there, only the rail row swipes.
    private func handleScroll(_ event: NSEvent) -> Bool {
        // New gesture: explicit phase, or a quiet gap (wheel mice send no phases).
        if event.phase == .began || event.timestamp - lastScrollAt > 0.3 {
            swipeX.reset()
            swipeY.reset()
            swipeLatched = false
        }
        lastScrollAt = event.timestamp

        // Normalize to "finger direction": our sign conventions assume natural
        // scrolling (deltas inverted from device motion). Users who turned it off
        // would otherwise get every swipe backwards.
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        let dx = event.scrollingDeltaX * sign
        let dy = event.scrollingDeltaY * sign
        let isMomentum = !event.momentumPhase.isEmpty

        guard state.phase == .expanded else {
            // Collapsed/compact: any decisive vertical swipe opens — direction-
            // agnostic so natural-scrolling preferences can't strand the gesture.
            if !swipeLatched, !isMomentum, abs(dy) > abs(dx), swipeY.add(dy) != 0 {
                swipeLatched = true
                state.expand()
            }
            return true
        }

        let fromTop = panel.frame.height - event.locationInWindow.y
        let onRail = fromTop <= IslandMetrics.railHeight + 4
        let tab = state.tab
        // Defer to the module's own scrolling only when it actually HAS content
        // to scroll — an empty shelf has no scroller and must not eat swipes.
        let moduleScrollsX = (tab == .shelf && !state.shelf.isEmpty) || tab == .bar
        let moduleScrollsY = (tab == .clipboard && !state.clipboard.items.isEmpty)
            || tab == .shortcuts || tab == .bar

        if abs(dx) >= abs(dy) {
            guard onRail || !moduleScrollsX else { return false }
            guard !swipeLatched, !isMomentum else { return true }
            let step = swipeX.add(dx)
            // Natural scrolling: fingers moving left produce negative deltaX —
            // and fingers-left should page to the NEXT module.
            if step != 0 {
                swipeLatched = true
                state.cycleTab(by: step > 0 ? -1 : 1)
            }
            return true
        } else {
            guard onRail || !moduleScrollsY else { return false }
            guard !swipeLatched, !isMomentum else { return true }
            if swipeY.add(dy) < 0 {
                swipeLatched = true
                state.collapseNow()
            }
            return true
        }
    }

    /// Island hull in global (bottom-left) coordinates, derived from the live
    /// (flipped, panel-local) hit rect.
    private func hullGlobalRect() -> CGRect {
        let hull = container.hullRect
        guard hull != .zero else { return panel.frame }
        let pf = panel.frame
        return CGRect(x: pf.minX + hull.minX,
                      y: pf.maxY - hull.maxY,
                      width: hull.width, height: hull.height)
    }

    /// Model-derived fallback used before SwiftUI reports its first live frame.
    private func syncHullRect() {
        let hull = currentHullSize
        let size = panel.frame.size
        container.hullRect = CGRect(x: (size.width - hull.width) / 2,
                                    y: 0,
                                    width: hull.width, height: hull.height)
    }

    /// Grow IMMEDIATELY (the SwiftUI spring needs room to draw into); shrink only
    /// after the close animation settles. At most two resizes per open/close cycle.
    private func resizePanel(for phase: IslandPhase) {
        // Resting phases share one pre-grown panel (no resize between them → smooth
        // springs); only expanded grows further.
        let target = phase == .expanded ? geometry.maxPanelRect : restingPanelRect
        guard target != panel.frame else { return }
        // The live SwiftUI frame re-reports right after any panel resize, so the hit
        // rect heals itself — no model-target snapping here.
        if target.width >= panel.frame.width && target.height >= panel.frame.height {
            panel.setFrame(target, display: true)
        } else {
            // Shrink only after the close spring has settled — Motion.closeSettle
            // is derived from the same spring, so the two can't drift apart.
            DispatchQueue.main.asyncAfter(deadline: .now() + Motion.closeSettle) { [weak self] in
                guard let self, self.state.phase == phase else { return }
                self.panel.setFrame(target, display: true)
            }
        }
    }
}
