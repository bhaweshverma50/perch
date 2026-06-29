import AppKit
import SwiftUI

/// Transparent, click-through, always-on-top panel the pet lives in — same recipe as
/// IslandPanel, but it never consumes mouse events (the menu bar underneath keeps
/// working) and it MOVES (the island panel never does).
final class PetPanel: NSPanel {
    init(side: CGFloat) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: side, height: side),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        ignoresMouseEvents = true        // click-through: never eats the menu bar
        isMovable = false
        hidesOnDeactivate = false
        animationBehavior = .none
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// What the SwiftUI view renders this tick — published by the controller's clock.
@MainActor
final class PetModel: ObservableObject {
    @Published var frame: CGImage?
    @Published var facingLeft = false
}

struct PetView: View {
    @ObservedObject var model: PetModel
    let side: CGFloat
    var body: some View {
        ZStack {
            if let f = model.frame {
                Image(decorative: f, scale: 1)
                    .interpolation(.none)          // crisp pixels (nearest-neighbor)
                    .resizable()
                    .frame(width: side, height: side)
                    .scaleEffect(x: model.facingLeft ? -1 : 1, y: 1)   // mirror to face left
            }
        }
        .frame(width: side, height: side)
    }
}

/// Drives the roaming pet: a low-rate clock advances a simple walk/idle state machine
/// (pure math in PetMotor), steps the animation frame, and moves the panel along the
/// menu-bar strip. Returns nil from init if sprites are missing (graceful no-op).
@MainActor
final class PetController {
    let panel: PetPanel
    private let geometry: NotchGeometry
    private let sprite: PetSprite
    private let model = PetModel()
    private let side: CGFloat
    private let footInset: CGFloat          // transparent px below the feet, scaled

    private enum Mode { case idle, walk }
    private var mode: Mode = .idle
    private var x: CGFloat = 0
    private var target: CGFloat = 0
    private var facingLeft = false
    private var modeUntil = Date()
    private var animElapsed: Double = 0
    private var lastTick = Date()
    private var timer: Timer?

    private let scale: CGFloat = 2
    private let speed: CGFloat = 60          // pt/sec stroll

    init?(geometry: NotchGeometry) {
        guard let sprite = PetSprite.load("eyes") else { return nil }
        self.geometry = geometry
        self.sprite = sprite
        self.side = CGFloat(sprite.manifest.frameSize) * scale
        self.footInset = 4 * scale / 2       // feet sit ~footInset above panel bottom
        panel = PetPanel(side: side)

        let host = NSHostingView(rootView: PetView(model: model, side: side))
        host.frame = NSRect(x: 0, y: 0, width: side, height: side)
        panel.contentView = host
        panel.sharingType = .readOnly

        x = walkRange.lowerBound
        target = x
        modeUntil = Date().addingTimeInterval(1)
        place()
        panel.orderFrontRegardless()

        let t = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        t.tolerance = 0.01
        timer = t
    }

    func teardown() {
        timer?.invalidate()
        timer = nil
        panel.close()
    }

    /// Walkable x-range for the sprite CENTER: the menu-bar strip to the right of the
    /// notch (status-item side), inset so the sprite never clips the screen edge.
    private var walkRange: ClosedRange<CGFloat> {
        let half = side / 2
        let lo = geometry.screen.midX + geometry.notchWidth / 2 + half + 8
        let hi = geometry.screen.maxX - half - 8
        guard hi > lo else { let m = geometry.screen.midX; return m...m }
        return lo...hi
    }

    /// Feet rest just under the menu bar's bottom edge; the sprite sits in the bar.
    private func place() {
        let feetY = geometry.screen.maxY - geometry.notchHeight
        panel.setFrameOrigin(NSPoint(x: x - side / 2, y: feetY - footInset))
    }

    private func tick() {
        let now = Date()
        let dt = min(now.timeIntervalSince(lastTick), 0.1)
        lastTick = now

        if Motion.reduceMotion {
            mode = .idle                     // frozen, just breathing-frame-0
        } else {
            switch mode {
            case .idle:
                if now >= modeUntil {
                    target = CGFloat.random(in: walkRange)
                    mode = .walk
                    animElapsed = 0
                }
            case .walk:
                if let f = PetMotor.facing(fromDx: target - x) { facingLeft = f }
                x = PetMotor.step(x: x, toward: target, speed: speed, dt: dt)
                if x == target {
                    mode = .idle
                    modeUntil = now.addingTimeInterval(Double.random(in: 1.5...4.5))
                    animElapsed = 0
                }
            }
        }

        animElapsed += dt
        let (imgs, fps) = sprite.images(for: mode == .walk ? "walk" : "idle")
        let idx = Motion.reduceMotion ? 0 : PetMotor.frameIndex(elapsed: animElapsed, fps: fps, count: imgs.count)
        if idx < imgs.count { model.frame = imgs[idx] }
        model.facingLeft = facingLeft
        place()
    }
}
