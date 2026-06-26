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

    /// Observed so the "Eye spacing" slider re-renders the live face as it drags.
    @ObservedObject private var settings = AppSettings.shared

    @State private var hovering = false
    @State private var boop = false              // tap: eyes shut + bounce
    @State private var bounce: CGFloat = 1
    /// Threads idle-dwell + pet detection across ticks (mutated in place; no @Published,
    /// so it never triggers a re-render — the TimelineView already drives redraw).
    @State private var motor = FaceMotor()

    // Eyes sit in the ~16-18pt chin below the notch. Round-ish so they read as eyes,
    // not slivers. Horizontal spacing is the user's `idleFaceEyeGap` (default 56 — a
    // tighter pair than the old 78 "frame the notch" look). Tuned against the live
    // notch — see IslandMetrics.idleFaceLip.
    private let eyeSize = CGSize(width: 11, height: 11)
    private let maxGlance: CGFloat = 3           // eyes drift at most 3pt toward cursor
    private let topMargin: CGFloat = 3           // gap from the bezel down to the eyes

    private var eyeGap: CGFloat { CGFloat(settings.idleFaceEyeGap) }

    /// Bottom padding that sits the eyes high in the lip (just under the notch), with
    /// the rest of the chin as room below to glance/bounce into.
    private var bottomInset: CGFloat { max(0, lipHeight - eyeSize.height - topMargin) }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: Motion.reduceMotion)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            // Read the pointer ON the tick (30fps) instead of a global mouse monitor —
            // the monitor fired a full re-render per mouse-move (100s/sec), which made
            // the idle face laggy and the transition out of it janky. The motor also
            // uses this same sample for idle-dwell + the pet (hover-sweep) detector.
            let cursor = NSEvent.mouseLocation
            let frame = motor.advance(now: t, cursor: cursor, hovering: hovering)

            // Reduce Motion pauses the timeline → no idle-dwell ticks; the face stays
            // its static awake self (today's behavior) rather than drifting to sleep.
            let mood = Motion.reduceMotion ? Mood.alert : Self.mood(idleSeconds: frame.idleSeconds)
            let petting = frame.petting && !Motion.reduceMotion
            let happy = (hovering || petting) && !boop
            let awake = mood == .alert || mood == .relaxed
            let blink = Motion.reduceMotion ? 1.0 : Self.blinkScale(at: t)
            let lid = Self.lidScale(blink: blink, mood: mood, boop: boop)
            let glance: CGSize = (Motion.reduceMotion || boop || happy || !awake)
                ? .zero
                : Self.eyeOffset(cursor: cursor, center: notchCenter, max: maxGlance)

            // The active character + its resolved expression + colour for this frame.
            let character = settings.activeCharacter
            let state = Self.faceState(mood: mood, hovering: hovering, boop: boop, petting: petting)
            let faceColor = resolvedColor(for: state, character: character)

            // Whole-face ambient motion (all zero under Reduce Motion since the timeline
            // is paused): a slow nod while dozing, a calm breathing scale while asleep,
            // a quick happy wiggle while being petted.
            let nodY: CGFloat = mood == .dozing ? CGFloat(sin(t * .pi * 2 / 3.0)) * 1.5 : 0
            let breathe: CGFloat = mood == .asleep ? 1 + CGFloat(sin(t * .pi * 2 / 4.0)) * 0.04 : 1
            let wiggleX: CGFloat = petting ? CGFloat(sin(t * .pi * 2 / 0.22)) * 2 : 0

            ZStack {
                if character.engine == .text {
                    // The whole character (face + arms) is a kaomoji string; frames swap
                    // by FaceState. minimumScaleFactor lets wide kaomoji shrink to fit the
                    // chin instead of clipping/wrapping.
                    Text(character.frame(for: state))
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(faceColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity)
                } else {
                    HStack(spacing: eyeGap) {
                        eye(lid: lid, anchor: Self.lidAnchor(mood), happy: happy, glance: glance,
                            shape: character.eyeShape, color: faceColor)
                        eye(lid: lid, anchor: Self.lidAnchor(mood), happy: happy, glance: glance,
                            shape: character.eyeShape, color: faceColor)
                    }
                    if mood == .asleep {
                        sleepZ(t: t, color: faceColor).offset(x: eyeGap / 2 + 16, y: -1)
                    }
                }
            }
            .scaleEffect(bounce * breathe)
            .offset(x: wiggleX, y: nodY)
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
        .accessibilityHidden(true)   // decorative; the notch's real affordances carry labels
    }

    /// One eye. Awake: a white blob that blinks (vertical squash) and drifts toward the
    /// cursor. Hover/pet: a happy upward arc (`◠`). Dozing: a heavy drooping lid. Asleep:
    /// a thin flat line. Tap: shut, briefly. The `lid`/`anchor` carry the mood; `happy`
    /// swaps to the arc; `glance` is pre-zeroed by the caller when the eyes are closed.
    private func eye(lid: CGFloat, anchor: UnitPoint, happy: Bool, glance: CGSize,
                     shape: EyeShapeKind, color: Color) -> some View {
        ZStack {
            if happy {
                HappyEyeArc()
                    .stroke(color, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            } else {
                eyeBase(shape)
                    .fill(color)
                    .scaleEffect(x: 1, y: lid, anchor: anchor)
            }
        }
        .frame(width: eyeSize.width, height: eyeSize.height)
        .offset(happy ? .zero : glance)
        .animation(Motion.reduceMotion ? nil : .easeInOut(duration: 0.14), value: happy)
    }

    /// The parametric eye silhouette per character (type-erased so the switch composes).
    private func eyeBase(_ shape: EyeShapeKind) -> AnyShape {
        switch shape {
        case .capsule: return AnyShape(Capsule())
        case .round:   return AnyShape(Circle())
        case .rect:    return AnyShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        }
    }

    /// Final eye colour: the user override wins, else the character's own per-mood/base
    /// tint, else white.
    private func resolvedColor(for state: FaceState, character: Character) -> Color {
        switch settings.idleFaceColor {
        case .character: return character.colorHex(for: state).flatMap(Color.hexOrNil) ?? .white
        case .accent:    return Island.accent
        default:         return settings.idleFaceColor.hex.flatMap(Color.hexOrNil) ?? .white
        }
    }

    /// A small "z" rising and fading beside the sleeping (parametric) face. Pure from `t`.
    private func sleepZ(t: TimeInterval, color: Color) -> some View {
        let p = t.truncatingRemainder(dividingBy: 2.4) / 2.4    // 0…1 loop
        return Text("z")
            .font(.system(size: 8, weight: .bold, design: .rounded))
            .foregroundStyle(color.opacity(sin(p * .pi) * 0.65))
            .offset(y: -CGFloat(p) * 7)
    }

    // MARK: - Eye geometry per mood (pure)

    /// Vertical lid scale (1 = wide open, ~0.1 = a thin line). Tap shut wins; then mood:
    /// asleep is a flat line, dozing a heavy half-lid that still blinks, awake the normal
    /// blink. Floored so the eye never fully vanishes.
    nonisolated static func lidScale(blink: CGFloat, mood: Mood, boop: Bool) -> CGFloat {
        if boop { return 0.12 }
        switch mood {
        case .asleep:           return 0.10
        case .dozing:           return 0.45 * blink
        case .alert, .relaxed:  return max(0.12, blink)
        }
    }

    /// Dozing lids droop from the TOP (anchor the squash at the bottom); every other
    /// state squashes about the center.
    nonisolated static func lidAnchor(_ mood: Mood) -> UnitPoint { mood == .dozing ? .bottom : .center }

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
