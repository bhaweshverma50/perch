import AppKit
import SwiftUI

/// The truly-idle notch's little face: eye · smile · eye, white on the black hull.
/// It blinks on a calm cycle, glances toward the pointer, widens its smile on hover,
/// and winks + bounces on a tap. Every motion degrades to a static face under
/// Reduce Motion — the resting bar must stay calm for vestibular-sensitive users.
///
/// Shown only in the `.idle` phase (nothing else going on) and only when the
/// `idleFaceEnabled` setting is on — the call site in `IslandRootView` gates
/// construction so this view isn't built at all when off.
///
/// The animation math (`blinkScale`, `eyeOffset`) is split into pure static
/// functions so it's deterministic and unit-tested.
struct IdleFace: View {
    /// Notch center in GLOBAL screen coords (bottom-left origin, à la
    /// `NSEvent.mouseLocation`) — the anchor the eyes glance away from.
    let notchCenter: CGPoint

    @State private var cursor: CGPoint = .zero
    @State private var hovering = false
    @State private var winkEye: Int? = nil       // index of the eye mid-wink (tap)
    @State private var bounce: CGFloat = 1        // tap bounce scale
    @State private var monitors: [Any] = []

    // The face is tiny so it tucks inside the ~32-38pt idle hull (height ≤ ~14pt).
    private let eyeSize = CGSize(width: 7, height: 9)
    private let smileSize = CGSize(width: 16, height: 7)
    private let spacing: CGFloat = 5
    private let maxGlance: CGFloat = 3            // eyes drift at most 3pt toward cursor

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: Motion.reduceMotion)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let blink = Motion.reduceMotion ? 1.0 : Self.blinkScale(at: t)
            let glance = Motion.reduceMotion
                ? .zero
                : Self.eyeOffset(cursor: cursor, center: notchCenter, max: maxGlance)

            HStack(spacing: hovering ? spacing + 1 : spacing) {
                eye(index: 0, blink: blink, glance: glance)
                SmileArc()
                    .stroke(.white, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    // Hover widens the grin a few points.
                    .frame(width: hovering ? smileSize.width + 4 : smileSize.width,
                           height: smileSize.height)
                    .animation(.easeOut(duration: 0.18), value: hovering)
                eye(index: 1, blink: blink, glance: glance)
            }
            .scaleEffect(bounce)
            .animation(Motion.reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.55),
                       value: bounce)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: react)
        .onAppear(perform: startTracking)
        .onDisappear(perform: stopTracking)
        .accessibilityHidden(true)   // decorative; the notch's real affordances carry labels
    }

    /// One eye: a white capsule that squashes vertically as it blinks (or winks) and
    /// drifts toward the cursor. The wink closes only the tapped eye.
    private func eye(index: Int, blink: CGFloat, glance: CGSize) -> some View {
        let squashed = winkEye == index ? 0.12 : blink
        return Capsule()
            .fill(.white)
            .frame(width: eyeSize.width, height: eyeSize.height)
            .scaleEffect(x: 1, y: max(0.1, squashed), anchor: .center)
            .offset(glance)
            .animation(Motion.reduceMotion ? nil : .easeInOut(duration: 0.10), value: winkEye)
    }

    // MARK: - Interaction

    /// Tap → a quick wink (one eye) plus a small bounce. Bounce is skipped under
    /// Reduce Motion; the wink still fires (it's a brief state flip, not looping).
    private func react() {
        let eye = Int.random(in: 0...1)
        winkEye = eye
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            if winkEye == eye { winkEye = nil }
        }
        guard !Motion.reduceMotion else { return }
        bounce = 1.08
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { bounce = 1 }
    }

    // MARK: - Cursor tracking

    /// Passive monitors feed the live pointer location into `cursor`. The global
    /// monitor catches movement anywhere on screen; the local one covers our own
    /// window (global monitors don't fire for the app's own events). Neither
    /// consumes the event. Both are removed on disappear.
    private func startTracking() {
        cursor = NSEvent.mouseLocation
        guard !Motion.reduceMotion else { return }   // a static face needn't track
        let mask: NSEvent.EventTypeMask = [.mouseMoved]
        let global = NSEvent.addGlobalMonitorForEvents(matching: mask) { _ in
            cursor = NSEvent.mouseLocation
        }
        if let global { monitors.append(global) }
        let local = NSEvent.addLocalMonitorForEvents(matching: mask) { event in
            cursor = NSEvent.mouseLocation
            return event
        }
        if let local { monitors.append(local) }
    }

    private func stopTracking() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
    }

    // MARK: - Pure animation math (unit-tested)

    /// Full blink cycle, seconds — the eyes are open for almost all of it.
    nonisolated static let blinkPeriod: TimeInterval = 3.6
    /// How long a single blink takes (the squash-and-open window).
    nonisolated static let blinkDuration: TimeInterval = 0.16

    /// Eye-height scale at time `t` (1.0 = wide open, ~0.12 = a thin line). Pure and
    /// periodic: derived only from `t` modulo `blinkPeriod`, so it's deterministic
    /// for a given timeline date — no `Date()` arithmetic, no per-frame state. The
    /// blink sits at the very end of each period and follows a smooth down-then-up
    /// half-sine so it reads as a squash rather than a hard cut.
    nonisolated static func blinkScale(at t: TimeInterval) -> CGFloat {
        let phase = t.truncatingRemainder(dividingBy: blinkPeriod)
        let start = blinkPeriod - blinkDuration
        guard phase >= start else { return 1.0 }
        let u = (phase - start) / blinkDuration          // 0…1 across the blink
        // sin(πu): 0 at the edges, 1 at the middle → maximal closure mid-blink.
        let closure = sin(u * .pi)
        let minScale: CGFloat = 0.12
        return 1.0 - (1.0 - minScale) * CGFloat(closure)
    }

    /// Eye offset (SwiftUI view space, top-left origin) glancing from `center`
    /// toward `cursor` (both screen coords, bottom-left origin). Direction is the
    /// unit vector center→cursor with the vertical flipped into view space;
    /// magnitude is clamped to `max`. A cursor at the center yields `.zero`.
    nonisolated static func eyeOffset(cursor: CGPoint, center: CGPoint, max: CGFloat) -> CGSize {
        let dx = cursor.x - center.x
        let dy = cursor.y - center.y
        let dist = (dx * dx + dy * dy).squareRoot()
        guard dist > 0.0001 else { return .zero }
        let mag = Swift.min(dist, max)
        // Screen y grows upward; view y grows downward → flip dy.
        return CGSize(width: dx / dist * mag, height: -dy / dist * mag)
    }
}

/// A shallow upturned arc — the idle face's smile. Shared by the live notch face
/// (`IdleFace`) and the static settings reference (`SettingsNotchPreview`) so the
/// two never drift.
struct SmileArc: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.midX, y: rect.maxY * 1.6)
        )
        return p
    }
}
