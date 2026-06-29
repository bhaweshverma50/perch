import AppKit
import SwiftUI

/// The truly-idle notch's little face: two eyes living in the slim "chin" below the
/// hardware notch (the notch itself is bezel-occluded, so the face lives in the lip).
/// The eyes carry all the character — they blink, glance toward the pointer, and shift
/// expression with mood and interaction:
///   • hover  → happy `^ ^` arcs
///   • pet (sweep the chin back-and-forth) → HEART eyes + a floating ♥ + a content wiggle
///   • tap    → surprised: wide eyes, raised brows, a "!" pop
///   • idle drift → relaxed → dozing (heavy lids) → asleep (closed + a big drifting ZZZ)
///   • music playing → eyes sway and a ♪ bobs alongside
/// Every motion degrades to a static pair of eyes under Reduce Motion.
///
/// Shown only in `.idle` when `idleFaceEnabled`; the call site in `IslandRootView` gates
/// construction. Pure animation/expression math lives in `CompanionFace`/`Character` and
/// is unit-tested.
struct IdleFace: View {
    /// Notch center in GLOBAL screen coords (bottom-left origin) — the eyes glance away from it.
    let notchCenter: CGPoint
    /// Visible chin height below the notch.
    let lipHeight: CGFloat
    /// Music presence drives a little sway + a ♪ accent when the face is awake.
    @ObservedObject var media: MediaBridge

    @ObservedObject private var settings = AppSettings.shared
    @State private var hovering = false
    @State private var boop = false               // tap → surprised
    @State private var bounce: CGFloat = 1
    @State private var motor = FaceMotor()

    private let maxGlance: CGFloat = 3
    private let bezelGap: CGFloat = 6             // room above the eyes for brows / accents

    private var character: Character { settings.activeCharacter }
    private var eyeSize: CGSize { CGSize(width: character.eyeW, height: character.eyeH) }
    private var eyeGap: CGFloat { CGFloat(settings.idleFaceEyeGap) }
    private var bottomInset: CGFloat { max(0, lipHeight - eyeSize.height - bezelGap) }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: Motion.reduceMotion)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let cursor = NSEvent.mouseLocation
            let frame = motor.advance(now: t, cursor: cursor, hovering: hovering)

            let mood = Motion.reduceMotion ? Mood.alert : Self.mood(idleSeconds: frame.idleSeconds)
            let petting = frame.petting && !Motion.reduceMotion
            let state = Self.faceState(mood: mood, hovering: hovering, boop: boop, petting: petting)
            let awake = mood == .alert || mood == .relaxed
            let playing = media.isPlaying && settings.showMusicLiveActivity
            let blink = Motion.reduceMotion ? 1.0 : Self.blinkScale(at: t)
            let lid = Self.lidScale(blink: blink, mood: mood, boop: boop)
            let color = resolvedColor(for: state)
            let glance: CGSize = (Motion.reduceMotion || boop || state == .happy || state == .pet || !awake)
                ? .zero
                : Self.eyeOffset(cursor: cursor, center: notchCenter, max: maxGlance)

            // Whole-face ambient motion (all zero under Reduce Motion — timeline paused).
            let nodY: CGFloat = mood == .dozing ? CGFloat(sin(t * .pi * 2 / 3.0)) * 1.5 : 0
            let breathe: CGFloat = mood == .asleep ? 1 + CGFloat(sin(t * .pi * 2 / 4.0)) * 0.04 : 1
            let wiggleX: CGFloat = petting ? CGFloat(sin(t * .pi * 2 / 0.22)) * 2 : 0
            let musicSway: CGFloat = (playing && awake && state == .idle) ? CGFloat(sin(t * .pi * 2 / 0.5)) * 2 : 0

            ZStack {
                HStack(spacing: eyeGap) {
                    eye(state: state, lid: lid, glance: glance, color: color, t: t)
                    eye(state: state, lid: lid, glance: glance, color: color, t: t)
                }
                .scaleEffect(bounce * breathe)
                .offset(x: wiggleX + musicSway, y: nodY)
                .animation(Motion.reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.55),
                           value: bounce)

                // Floating accent beside the eyes: ZZZ (sleep) / ♥ (pet) / ! (tap) / ♪ (music).
                accent(state: state, playing: playing, t: t)
                    .offset(x: eyeGap / 2 + 20, y: -2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture(perform: react)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, bottomInset)
        }
        .accessibilityHidden(true)
    }

    // MARK: - One eye (brow + shape + shine)

    @ViewBuilder
    private func eye(state: FaceState, lid: CGFloat, glance: CGSize, color: Color, t: TimeInterval) -> some View {
        ZStack {
            // Raised brow on the surprised (tap) beat.
            if state == .boop {
                Capsule()
                    .fill(color)
                    .frame(width: eyeSize.width * 0.9, height: 2.2)
                    .offset(y: -eyeSize.height * 0.72)
            }

            switch state {
            case .happy:
                HappyEyeArc().stroke(color, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
            case .pet:
                HeartShape().fill(Self.heartColor)          // heart eyes
            default:
                ZStack(alignment: .topTrailing) {
                    eyeBase(character.eyeShape)
                        .fill(color)
                        .scaleEffect(x: state == .boop ? 1.12 : 1, y: lid,
                                     anchor: character.eyeShape == .rect && mood(of: state) == .dozing ? .bottom : .center)
                    // Shine: a tiny highlight that reads as a lively pupil-glint. Hidden
                    // when the eye is squinted shut (sleep) so it doesn't float on a line.
                    if lid > 0.5 {
                        Circle().fill(.white.opacity(0.9))
                            .frame(width: 2.4, height: 2.4)
                            .offset(x: -1.5, y: 1.5)
                    }
                }
            }
        }
        .frame(width: eyeSize.width, height: eyeSize.height)
        .offset(state == .happy || state == .pet ? .zero : glance)
        .animation(Motion.reduceMotion ? nil : .easeInOut(duration: 0.14), value: state)
    }

    /// Mood implied by an expression (for the dozing lid anchor) — small helper.
    private func mood(of state: FaceState) -> Mood {
        switch state { case .sleepy: return .dozing; case .asleep: return .asleep; default: return .alert }
    }

    private func eyeBase(_ shape: EyeShapeKind) -> AnyShape {
        switch shape {
        case .capsule: return AnyShape(Capsule())
        case .round:   return AnyShape(Circle())
        case .rect:    return AnyShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        }
    }

    // MARK: - Floating accent

    @ViewBuilder
    private func accent(state: FaceState, playing: Bool, t: TimeInterval) -> some View {
        if state == .asleep {
            sleepZ(t: t)
        } else if state == .pet {
            floatSymbol("♥", color: Self.heartColor, t: t, size: 11)
        } else if state == .boop {
            Text("!").font(.system(size: 12, weight: .heavy, design: .rounded))
                .foregroundStyle(Island.accent)
                .offset(y: -4)
        } else if playing {
            // ♪ bobbing along to the (rare-in-idle) background music.
            Text("♪").font(.system(size: 11, weight: .bold))
                .foregroundStyle(Island.accent)
                .offset(y: Motion.reduceMotion ? 0 : CGFloat(sin(t * .pi * 2 / 0.5)) * 2)
        }
    }

    /// A big stacked "Z z" drifting up and fading — the sleep accent. Pure from `t`.
    private func sleepZ(t: TimeInterval) -> some View {
        let p = t.truncatingRemainder(dividingBy: 2.6) / 2.6
        return Text("Z")
            .font(.system(size: 13, weight: .heavy, design: .rounded))
            .foregroundStyle(.white.opacity(Motion.reduceMotion ? 0.6 : sin(p * .pi) * 0.7))
            .overlay(alignment: .topTrailing) {
                Text("z").font(.system(size: 8, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(Motion.reduceMotion ? 0.5 : sin(p * .pi) * 0.6))
                    .offset(x: 7, y: -5)
            }
            .offset(y: Motion.reduceMotion ? -4 : -CGFloat(p) * 9)
    }

    private func floatSymbol(_ s: String, color: Color, t: TimeInterval, size: CGFloat) -> some View {
        let p = t.truncatingRemainder(dividingBy: 1.4) / 1.4
        return Text(s)
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(color.opacity(Motion.reduceMotion ? 0.8 : sin(p * .pi) * 0.9))
            .offset(y: Motion.reduceMotion ? -4 : -CGFloat(p) * 8)
    }

    // MARK: - Colour

    private func resolvedColor(for state: FaceState) -> Color {
        switch settings.idleFaceColor {
        case .character: return character.colorHex(for: state).flatMap(Color.hexOrNil) ?? .white
        case .accent:    return Island.accent
        default:         return settings.idleFaceColor.hex.flatMap(Color.hexOrNil) ?? .white
        }
    }

    static let heartColor = Color(red: 1.0, green: 0.42, blue: 0.62)

    // MARK: - Eye geometry per mood (pure)

    nonisolated static func lidScale(blink: CGFloat, mood: Mood, boop: Bool) -> CGFloat {
        if boop { return 1.0 }                       // surprised: wide, not shut
        switch mood {
        case .asleep:           return 0.10
        case .dozing:           return 0.45 * blink
        case .alert, .relaxed:  return max(0.12, blink)
        }
    }

    // MARK: - Interaction

    /// Tap → a surprised beat: brows up + "!" + a small recoil bounce.
    private func react() {
        boop = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { boop = false }
        guard !Motion.reduceMotion else { return }
        bounce = 1.12
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { bounce = 1 }
    }

    // MARK: - Pure animation math (unit-tested in IdleFaceTests / CompanionTests)

    nonisolated static let blinkPeriod: TimeInterval = 3.6
    nonisolated static let blinkDuration: TimeInterval = 0.16

    nonisolated static func blinkScale(at t: TimeInterval) -> CGFloat {
        let phase = t.truncatingRemainder(dividingBy: blinkPeriod)
        let start = blinkPeriod - blinkDuration
        guard phase >= start else { return 1.0 }
        let u = (phase - start) / blinkDuration
        let closure = sin(u * .pi)
        let minScale: CGFloat = 0.12
        return 1.0 - (1.0 - minScale) * CGFloat(closure)
    }

    nonisolated static func eyeOffset(cursor: CGPoint, center: CGPoint, max: CGFloat) -> CGSize {
        let dx = cursor.x - center.x
        let dy = cursor.y - center.y
        let dist = (dx * dx + dy * dy).squareRoot()
        guard dist > 0.0001 else { return .zero }
        let mag = Swift.min(dist, max)
        return CGSize(width: dx / dist * mag, height: -dy / dist * mag)
    }
}

/// A happy closed eye: an arc bowing upward (`◠`). Shared by the live face and the
/// settings reference so the two never drift.
struct HappyEyeArc: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY),
                       control: CGPoint(x: rect.midX, y: rect.minY - rect.height * 0.25))
        return p
    }
}

/// A small heart for "heart eyes" — two lobes into a point.
struct HeartShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: w * 0.5, y: h * 0.95))
        p.addCurve(to: CGPoint(x: 0, y: h * 0.28),
                   control1: CGPoint(x: w * 0.15, y: h * 0.72),
                   control2: CGPoint(x: 0, y: h * 0.5))
        p.addArc(center: CGPoint(x: w * 0.25, y: h * 0.28), radius: w * 0.25,
                 startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        p.addArc(center: CGPoint(x: w * 0.75, y: h * 0.28), radius: w * 0.25,
                 startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        p.addCurve(to: CGPoint(x: w * 0.5, y: h * 0.95),
                   control1: CGPoint(x: w, y: h * 0.5),
                   control2: CGPoint(x: w * 0.85, y: h * 0.72))
        p.closeSubpath()
        return p
    }
}
