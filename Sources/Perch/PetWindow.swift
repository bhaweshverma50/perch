import AppKit
import Combine
import SwiftUI

/// Transparent, click-through, always-on-top panel the pet lives in. FIXED over the
/// notch + a band below it (the pet moves INSIDE the panel, the panel never moves).
/// Same recipe as IslandPanel, but never consumes mouse events.
final class PetPanel: NSPanel {
    init(rect: NSRect) {
        super.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        ignoresMouseEvents = true        // click-through: never eats the notch/menu bar
        isMovable = false
        hidesOnDeactivate = false
        animationBehavior = .none
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// What the SwiftUI view renders this tick — published by the controller's clock.
/// `px`/`py` are the sprite CENTER in panel (top-left) coordinates.
@MainActor
final class PetModel: ObservableObject {
    @Published var frame: CGImage?
    @Published var facingLeft = false
    @Published var px: CGFloat = 0
    @Published var py: CGFloat = 0
}

/// The pet sits BEHIND a black notch hull (fused with the real notch) so it can hide
/// inside the notch and peek out the bottom/sides.
struct PetView: View {
    @ObservedObject var model: PetModel
    let side: CGFloat
    let panel: CGSize
    let notchWidth: CGFloat
    let hullHeight: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let f = model.frame {
                Image(decorative: f, scale: 1)
                    .interpolation(.none)                 // crisp pixels
                    .resizable()
                    .frame(width: side, height: side)
                    .scaleEffect(x: model.facingLeft ? -1 : 1, y: 1)
                    .position(x: model.px, y: model.py)   // sprite center
            }
            // Black hull over the real notch — the "house" the pet hides behind.
            IslandShape(bottomRadius: 9)
                .fill(.black)
                .frame(width: notchWidth, height: hullHeight)
                .position(x: panel.width / 2, y: hullHeight / 2)
        }
        .frame(width: panel.width, height: panel.height, alignment: .topLeading)
    }
}

/// Drives the pet: a small state machine (slide under the notch / hide inside it / peek
/// out the side), moving the sprite within the fixed panel. Visible only while the
/// island is idle (hidden during music/HUD/expanded). nil init if sprites are missing.
@MainActor
final class PetController {
    let panel: PetPanel
    private let geometry: NotchGeometry
    private let sprite: PetSprite
    private let model = PetModel()
    private let state: IslandState

    private let side: CGFloat
    private let hullHeight: CGFloat
    private let centerX: CGFloat
    private let baseY: CGFloat            // resting sprite-center y (peeking under notch)
    private let underHalf: CGFloat        // x travel each way under the notch
    private let speed: CGFloat = 52

    private enum Phase { case slide, hiding, peeking }
    private var phase: Phase = .slide
    private var tx: CGFloat = 0
    private var ty: CGFloat = 0
    private var facingLeft = false
    private var dwellUntil = Date()
    private var idleSince = Date()        // for the doze→sleep frames
    private var anim = "idle"
    private var animElapsed: Double = 0
    private var lastTick = Date()
    private var timer: Timer?
    private var bag = Set<AnyCancellable>()

    private let pointScale: CGFloat = 1.5  // 24px → 36pt (crisp 3x on a 2x notch display)

    init?(geometry: NotchGeometry, state: IslandState) {
        guard let sprite = PetSprite.load("cat") ?? PetSprite.load("eyes") else { return nil }
        self.geometry = geometry
        self.sprite = sprite
        self.state = state
        self.side = CGFloat(sprite.manifest.frameSize) * pointScale

        let hullExtra: CGFloat = 6
        hullHeight = geometry.notchHeight + hullExtra
        let panelW = geometry.notchWidth + 2 * (side + 14)
        let panelH = hullHeight + side + 6
        centerX = panelW / 2
        baseY = hullHeight + side / 2 - 8         // sits just under the notch, fully visible
        underHalf = max(8, geometry.notchWidth / 2 - 6)

        let origin = NSPoint(x: geometry.screen.midX - panelW / 2,
                             y: geometry.screen.maxY - panelH)
        panel = PetPanel(rect: NSRect(origin: origin, size: CGSize(width: panelW, height: panelH)))
        let host = NSHostingView(rootView: PetView(model: model, side: side,
                                                   panel: CGSize(width: panelW, height: panelH),
                                                   notchWidth: geometry.notchWidth, hullHeight: hullHeight))
        host.frame = NSRect(origin: .zero, size: CGSize(width: panelW, height: panelH))
        panel.contentView = host
        panel.sharingType = .readOnly

        model.px = centerX; model.py = baseY
        tx = centerX; ty = baseY
        dwellUntil = Date().addingTimeInterval(0.8)

        // Visible only while the island is idle — during music/HUD/expanded the island
        // owns the notch region, so the pet steps offstage (and the clock pauses).
        state.$phase.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] phase in self?.setVisible(phase == .idle) }
            .store(in: &bag)
        setVisible(state.phase == .idle)
    }

    func teardown() {
        timer?.invalidate(); timer = nil
        bag.removeAll()
        panel.close()
    }

    private func setVisible(_ visible: Bool) {
        if visible {
            guard timer == nil else { return }
            lastTick = Date()
            panel.orderFrontRegardless()
            let t = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            t.tolerance = 0.01
            timer = t
        } else {
            timer?.invalidate(); timer = nil
            panel.orderOut(nil)
        }
    }

    /// Pick the next behavior + target when the current dwell ends.
    private func nextBehavior(now: Date) {
        switch phase {
        case .slide:
            let roll = Double.random(in: 0..<1)
            if roll < 0.25 {                       // duck inside the notch
                phase = .hiding; tx = centerX; ty = hullHeight * 0.5
            } else if roll < 0.5 {                 // pop out a side
                phase = .peeking
                let left = Bool.random()
                tx = centerX + (left ? -1 : 1) * (geometry.notchWidth / 2 + side * 0.25)
                ty = baseY - 4
            } else {                               // amble to a new spot under the notch
                phase = .slide
                tx = centerX + CGFloat.random(in: -underHalf...underHalf)
                ty = baseY
            }
        case .hiding:                              // emerge from a side after hiding
            phase = .peeking
            let left = Bool.random()
            tx = centerX + (left ? -1 : 1) * (geometry.notchWidth / 2 + side * 0.25)
            ty = baseY - 4
        case .peeking:                             // retreat back under the notch
            phase = .slide; tx = centerX + CGFloat.random(in: -underHalf...underHalf); ty = baseY
        }
        animElapsed = 0
    }

    private func tick() {
        let now = Date()
        let dt = min(now.timeIntervalSince(lastTick), 0.1)
        lastTick = now

        let moving: Bool
        if Motion.reduceMotion {
            model.px = centerX; model.py = baseY; moving = false; phase = .slide
        } else {
            let nx = PetMotor.step(x: model.px, toward: tx, speed: speed, dt: dt)
            let ny = PetMotor.step(x: model.py, toward: ty, speed: speed, dt: dt)
            if let f = PetMotor.facing(fromDx: tx - model.px) { facingLeft = f }
            moving = abs(nx - model.px) > 0.05 || abs(ny - model.py) > 0.05
            model.px = nx; model.py = ny
            let arrived = abs(nx - tx) < 0.5 && abs(ny - ty) < 0.5
            if arrived {
                if now >= dwellUntil {
                    nextBehavior(now: now)
                    dwellUntil = now.addingTimeInterval(Double.random(in: 1.2...3.2))
                    if phase == .slide { idleSince = now }
                }
            }
        }

        // Choose animation from phase + motion.
        let restingLong = now.timeIntervalSince(idleSince) > 12
        let want: String
        if moving { want = "walk" }
        else if phase == .peeking { want = "happy" }
        else if phase == .slide && restingLong { want = "sleep" }
        else { want = "idle" }
        if want != anim { anim = want; animElapsed = 0 }
        animElapsed += dt

        let (imgs, fps) = sprite.images(for: anim)
        let idx = Motion.reduceMotion ? 0 : PetMotor.frameIndex(elapsed: animElapsed, fps: fps, count: imgs.count)
        if idx < imgs.count { model.frame = imgs[idx] }
        model.facingLeft = facingLeft
    }
}
