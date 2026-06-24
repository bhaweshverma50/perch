import AppKit
import SwiftUI

/// The truly-idle notch's little face: two white eyes living in a slim "chin" below
/// the hardware notch (the notch itself is bezel-occluded, so the face can't live up
/// there). No mouth — the eyes carry all the character: they blink on a calm cycle,
/// glance toward the pointer, and curve into happy `^ ^` arcs when you hover the chin.
/// A tap "boops" them shut with a small bounce. Every motion degrades to a static
/// pair of eyes under Reduce Motion.
///
/// IMPORTANT: the face does NOT expand the island. Its hit area is only the eye row;
/// hovering/tapping it emotes, it never opens the island. Expansion lives on the
/// notch strip ABOVE the chin (wired in `IslandRootView`) — you reach UP to the notch
/// to open, you poke the face to play with it.
///
/// Shown only in the `.idle` phase and only when `idleFaceEnabled` is on — the call
/// site in `IslandRootView` gates construction so this view isn't built when off.
///
/// The animation math (`blinkScale`, `eyeOffset`) is split into pure static functions
/// so it's deterministic and unit-tested.
struct IdleFace: View {
    /// Notch center in GLOBAL screen coords (bottom-left origin, à la
    /// `NSEvent.mouseLocation`) — the anchor the eyes glance away from.
    let notchCenter: CGPoint
    /// Visible chin height below the notch. The eyes are centered in it (equal space
    /// above and below) so they have room to blink, glance, and bounce comfortably.
    let lipHeight: CGFloat

    @State private var cursor: CGPoint = .zero
    @State private var hovering = false
    @State private var boop = false              // tap: eyes shut + bounce
    @State private var bounce: CGFloat = 1
    @State private var monitors: [Any] = []

    // Eyes sit in the ~16-18pt chin below the notch. Round-ish so they read as eyes,
    // not slivers; spread wide so they frame the notch rather than huddle in the
    // middle. Tuned against the live notch — see IslandMetrics.idleFaceLip.
    private let eyeSize = CGSize(width: 11, height: 11)
    private let eyeGap: CGFloat = 78             // gap between the two eyes
    private let maxGlance: CGFloat = 3           // eyes drift at most 3pt toward cursor
    private let topMargin: CGFloat = 3           // gap from the bezel down to the eyes

    /// Bottom padding that sits the eyes high in the lip (just under the notch), with
    /// the rest of the chin as room below to glance/bounce into.
    private var bottomInset: CGFloat { max(0, lipHeight - eyeSize.height - topMargin) }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: Motion.reduceMotion)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let blink = Motion.reduceMotion ? 1.0 : Self.blinkScale(at: t)
            let glance = Motion.reduceMotion
                ? .zero
                : Self.eyeOffset(cursor: cursor, center: notchCenter, max: maxGlance)

            HStack(spacing: eyeGap) {
                eye(blink: blink, glance: glance)
                eye(blink: blink, glance: glance)
            }
            .scaleEffect(bounce)
            .animation(Motion.reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.55),
                       value: bounce)
            // Hit area = the full-width chin row (eye height), so hovering anywhere
            // along the lip reacts. It stays short, so the occluded notch strip above
            // keeps expansion; poking the face never opens the island.
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture(perform: react)
            // The hull's top hugs the bezel (occluded); the visible chin is the bottom
            // lip. Center the eyes in it so they land in real pixels with equal room.
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, bottomInset)
        }
        .onAppear(perform: startTracking)
        .onDisappear(perform: stopTracking)
        .accessibilityHidden(true)   // decorative; the notch's real affordances carry labels
    }

    /// One eye. At rest: a white blob that blinks (vertical squash) and drifts toward
    /// the cursor. On hover: a happy upward arc (`◠`). On tap: shut, briefly.
    private func eye(blink: CGFloat, glance: CGSize) -> some View {
        let happy = hovering && !boop
        return ZStack {
            if happy {
                HappyEyeArc()
                    .stroke(.white, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            } else {
                Capsule()
                    .fill(.white)
                    .scaleEffect(x: 1, y: boop ? 0.12 : max(0.12, blink), anchor: .center)
            }
        }
        .frame(width: eyeSize.width, height: eyeSize.height)
        .offset(happy ? .zero : glance)
        .animation(Motion.reduceMotion ? nil : .easeInOut(duration: 0.14), value: hovering)
        .animation(Motion.reduceMotion ? nil : .easeInOut(duration: 0.10), value: boop)
    }

    // MARK: - Interaction

    /// Tap → "boop": both eyes shut for a beat, plus a small bounce. The bounce is
    /// skipped under Reduce Motion; the shut is a brief state flip (not looping) so it
    /// stays.
    private func react() {
        boop = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) { boop = false }
        guard !Motion.reduceMotion else { return }
        bounce = 1.10
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) { bounce = 1 }
    }

    // MARK: - Cursor tracking

    /// Passive monitors feed the live pointer location into `cursor`. The global
    /// monitor catches movement anywhere on screen; the local one covers our own
    /// window (global monitors don't fire for the app's own events). Neither consumes
    /// the event. Both are removed on disappear.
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
    /// periodic: derived only from `t` modulo `blinkPeriod`, so it's deterministic for
    /// a given timeline date — no `Date()` arithmetic, no per-frame state. The blink
    /// sits at the very end of each period and follows a smooth down-then-up half-sine
    /// so it reads as a squash rather than a hard cut.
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

    /// Eye offset (SwiftUI view space, top-left origin) glancing from `center` toward
    /// `cursor` (both screen coords, bottom-left origin). Direction is the unit vector
    /// center→cursor with the vertical flipped into view space; magnitude is clamped to
    /// `max`. A cursor at the center yields `.zero`.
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

/// A happy closed eye: an arc bowing upward (`◠`), bottom corners anchored. Shared by
/// the live notch face and the static settings reference so the two never drift.
struct HappyEyeArc: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY),
            control: CGPoint(x: rect.midX, y: rect.minY - rect.height * 0.25)
        )
        return p
    }
}
