import AppKit
import Combine
import SwiftUI

/// Borderless, non-activating panel that floats over the notch / menu-bar area.
/// Sized to the collapsed notch normally; grows to the expanded rect only while the
/// island is open so the transparent window never blocks clicks elsewhere.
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

@MainActor
final class IslandWindowController {
    let panel: IslandPanel
    let geometry: NotchGeometry
    private let state: IslandState
    private var bag = Set<AnyCancellable>()

    /// While collapsed the panel hugs the notch exactly (invisible, click-honest);
    /// it gains the lip only while the pomodoro glow needs pixels below the bezel.
    private var desiredCollapsedRect: CGRect {
        state.pomodoro.isActive ? geometry.glowRect : geometry.collapsedRect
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
        panel.contentView = hosting

        // Ground truth for the collapse guard: global pointer vs current panel frame.
        state.isPointerInside = { [weak self] in
            guard let self else { return false }
            return self.panel.frame.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation)
        }

        // Window grows BEFORE the open animation and shrinks AFTER the close one, so
        // the SwiftUI spring always has room to draw.
        state.onExpansionChange = { [weak self] expanded in
            guard let self else { return }
            if expanded {
                self.panel.setFrame(self.geometry.expandedRect, display: true)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { [weak self] in
                    guard let self, !self.state.isExpanded else { return }
                    self.panel.setFrame(self.desiredCollapsedRect, display: true)
                }
            }
        }

        // Pomodoro start/stop changes whether the collapsed panel needs the glow lip.
        // objectWillChange fires BEFORE the mutation, so re-evaluate on the next runloop
        // turn. Ticks while running are no-ops (target rect unchanged).
        state.pomodoro.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.syncCollapsedFrame() }
            }
            .store(in: &bag)

        panel.orderFrontRegardless()
    }

    private func syncCollapsedFrame() {
        guard !state.isExpanded else { return }
        let target = desiredCollapsedRect
        if panel.frame != target { panel.setFrame(target, display: true) }
    }
}
