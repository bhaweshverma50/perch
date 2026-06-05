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
}

/// Click-through honesty: the pre-grown panel is mostly transparent margin — clicks
/// outside the island hull must fall through to the menu bar / desktop beneath.
final class HullHitTestView: NSView {
    /// Island hull in this view's coordinates (bottom-left origin). Updated by the
    /// controller whenever phase / tab / content counts change.
    var hullRect: CGRect = .zero

    override func hitTest(_ point: NSPoint) -> NSView? {
        // `point` arrives in the superview's coordinate space.
        let p = convert(point, from: superview)
        guard hullRect.insetBy(dx: -2, dy: -2).contains(p) else { return nil }
        return super.hitTest(point)
    }
}

@MainActor
final class IslandWindowController {
    let panel: IslandPanel
    let geometry: NotchGeometry
    private let state: IslandState
    private let container = HullHitTestView()
    private var bag = Set<AnyCancellable>()

    private var metrics: IslandMetrics { geometry.metrics }

    /// The hull the island currently wants — phase- and content-dependent.
    private var currentHullSize: CGSize {
        metrics.hullSize(phase: state.phase, tab: state.tab,
                         shelfCount: state.shelf.count,
                         barItems: state.menuBar.visible.count + state.menuBar.hidden.count)
    }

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

        // Ground truth for the collapse guard: global pointer vs the island HULL —
        // not the panel frame, which is pre-grown far beyond the visible island.
        state.isPointerInside = { [weak self] in
            guard let self else { return false }
            return self.hullGlobalRect().insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation)
        }

        state.onPhaseChange = { [weak self] phase in self?.resizePanel(for: phase) }

        // Hull also changes with tab switches / shelf count while expanded — keep the
        // hit-test rect honest.
        state.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.syncHullRect() }
            }
            .store(in: &bag)

        syncHullRect()
        panel.orderFrontRegardless()
    }

    /// Island hull in global (bottom-left) coordinates: top-anchored, centered in
    /// the panel.
    private func hullGlobalRect() -> CGRect {
        let hull = currentHullSize
        let pf = panel.frame
        return CGRect(x: pf.midX - hull.width / 2, y: pf.maxY - hull.height,
                      width: hull.width, height: hull.height)
    }

    private func syncHullRect() {
        let hull = currentHullSize
        let size = panel.frame.size
        container.hullRect = CGRect(x: (size.width - hull.width) / 2,
                                    y: size.height - hull.height,
                                    width: hull.width, height: hull.height)
    }

    /// Grow IMMEDIATELY (the SwiftUI spring needs room to draw into); shrink only
    /// after the close animation settles. At most two resizes per open/close cycle.
    private func resizePanel(for phase: IslandPhase) {
        let target = phase == .expanded
            ? geometry.maxPanelRect
            : geometry.panelRect(forHull: currentHullSize)
        if target.width >= panel.frame.width && target.height >= panel.frame.height {
            panel.setFrame(target, display: true)
            syncHullRect()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                guard let self, self.state.phase == phase else { return }
                self.panel.setFrame(target, display: true)
                self.syncHullRect()
            }
        }
    }
}
