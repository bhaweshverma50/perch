import SwiftUI

/// Animated weather backdrop drawn over the open island. Particle effects (rain/snow)
/// are layered front/back for DEPTH — a near sharp layer over a far, smaller, dimmer,
/// blurred one (parallax). `strength` (0…1) is how heavy the precipitation is (drizzle
/// few + small, downpour many + long); `intensity` (0…1) is the user's animation level.
/// Rain falls + slants along the wind and splashes off the bottom edge. Honors Reduce
/// Motion (a calm static frame).
struct WeatherBackdrop: View {
    let effect: WeatherEffect
    /// Precipitation heaviness 0…1 (drizzle → downpour). Unused by sun/clouds/fog.
    var strength: Double = 0.7
    let intensity: Double
    let isDay: Bool
    var windKph: Double = 0
    /// Meteorological direction the wind comes FROM (deg); sets the rain slant.
    var windFromDegrees: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if intensity <= 0 {
                Color.clear
            } else {
                content
            }
        }
        .allowsHitTesting(false)
    }

    // Only PRECIPITATION draws here (rain/snow/thunder). Sun, clouds, and fog are the
    // sky's job now (WeatherSky) — the backdrop is the foreground weather over content.
    @ViewBuilder private var content: some View {
        switch effect {
        case .rain:    PrecipitationCanvas(kind: .rain, intensity: intensity, strength: strength, lightning: false, wind: windKph, windDir: windFromDegrees, reduce: reduceMotion)
        case .thunder: PrecipitationCanvas(kind: .rain, intensity: intensity, strength: strength, lightning: true,  wind: windKph, windDir: windFromDegrees, reduce: reduceMotion)
        case .snow:    PrecipitationCanvas(kind: .snow, intensity: intensity, strength: strength, lightning: false, wind: windKph, windDir: windFromDegrees, reduce: reduceMotion)
        case .sun, .clouds, .fog: Color.clear
        }
    }
}

// MARK: - Deterministic hash noise (no stored RNG, no Date in state)

private func hash01(_ i: Int, _ salt: Int) -> Double {
    let x = sin(Double(i) * 12.9898 + Double(salt) * 78.233) * 43758.5453
    return x - floor(x)
}

private func windFactor(_ wind: Double) -> Double { 0.4 + min(max(wind, 0), 40) / 33 }

// MARK: - Rain / snow / thunder (depth-layered, strength-driven)

private struct PrecipitationCanvas: View {
    enum Kind { case rain, snow }
    let kind: Kind
    let intensity: Double
    let strength: Double
    let lightning: Bool
    let wind: Double
    let windDir: Double
    let reduce: Bool

    /// Total particle count scales with BOTH heaviness and the animation level.
    private var count: Int {
        let maxN = kind == .rain ? 120.0 : 85.0
        let s = max(0.12, min(1, strength))
        return max(6, Int(maxN * s * (0.5 + 0.5 * max(0, min(1, intensity)))))
    }

    /// Eastward drift over a full fall, fraction of height (positive = right).
    private var slantFraction: CGFloat {
        let east = -sin(windDir * .pi / 180)
        return CGFloat(east * (min(max(wind, 0), 45) / 45)) * 0.7
    }

    var body: some View {
        if reduce {
            Canvas { ctx, size in
                draw(&ctx, size: size, t: 0.4, flash: 0, near: false)
                draw(&ctx, size: size, t: 0.4, flash: 0, near: true)
            }
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: false)) { tl in
                let t = tl.date.timeIntervalSinceReferenceDate
                ZStack {
                    // Far layer: smaller, dimmer, slower, softly blurred → sits "behind".
                    Canvas { ctx, size in draw(&ctx, size: size, t: t, flash: 0, near: false) }
                        .blur(radius: 2.2)
                    // Near layer: sharp, with the lightning flash.
                    Canvas { ctx, size in draw(&ctx, size: size, t: t, flash: flashOpacity(t), near: true) }
                }
            }
        }
    }

    private func flashOpacity(_ t: TimeInterval) -> Double {
        guard lightning else { return 0 }
        let cycle = t.truncatingRemainder(dividingBy: 5.5)
        if cycle < 0.06 { return 0.5 * intensity }
        if cycle < 0.14 { return 0.22 * intensity }
        if cycle < 0.20 { return 0.30 * intensity }
        return 0
    }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize, t: TimeInterval, flash: Double, near: Bool) {
        let w = size.width, h = size.height
        let slantPx = slantFraction * h
        let vy = h + 10, vx = slantPx
        let vmag = max(1, hypot(vx, vy))
        let (ux, uy) = (vx / vmag, vy / vmag)
        let baseAlpha = kind == .rain ? 0.46 : 0.62

        for i in 0..<count {
            // Depth 0 (far) … 1 (near); split the population between the two layers.
            let depth = hash01(i, 9)
            if (depth >= 0.5) != near { continue }

            let sizeScale = 0.5 + depth * 0.95      // far smaller, near bigger
            let speedScale = 0.55 + depth * 0.75    // far slower → parallax
            let alpha = baseAlpha * (0.35 + depth * 0.65)

            let lane = hash01(i, 0)
            let startX = (lane * (w + abs(slantPx))) - (slantPx > 0 ? slantPx : 0)
            let spd = (0.7 + hash01(i, 1) * 0.6) * speedScale

            if kind == .rain {
                let fall = 0.6 * spd
                let cyc = (hash01(i, 2) + t * fall).truncatingRemainder(dividingBy: 1.3)
                if cyc <= 1.0 {
                    let x = startX + slantPx * cyc
                    let y = cyc * (h + 10)
                    let len = (6 + strength * 13 + hash01(i, 3) * 6) * sizeScale
                    var p = Path()
                    p.move(to: CGPoint(x: x, y: y))
                    p.addLine(to: CGPoint(x: x - ux * len, y: y - uy * len))
                    ctx.stroke(p, with: .color(.white.opacity(alpha)),
                               lineWidth: (0.6 + strength * 0.9) * (0.7 + depth * 0.6))
                } else {
                    let landX = startX + slantPx * (h / (h + 10))
                    let sp = (cyc - 1.0) / 0.3
                    let r = CGFloat(sp) * (4 + 5 * sizeScale)
                    ctx.stroke(Path(ellipseIn: CGRect(x: landX - r, y: h - r * 0.5, width: r * 2, height: r)),
                               with: .color(.white.opacity(alpha * (1 - sp) * 0.85)), lineWidth: 1)
                    let by = h - sin(sp * .pi) * (7 + 5 * sizeScale)
                    for dx in [-4.0, 4.0] {
                        ctx.fill(Path(ellipseIn: CGRect(x: landX + dx - 1, y: by - 1, width: 2, height: 2)),
                                 with: .color(.white.opacity(alpha * (1 - sp))))
                    }
                }
            } else {
                let fall = 0.16 * spd
                let yNorm = (hash01(i, 2) + t * fall).truncatingRemainder(dividingBy: 1.1) - 0.05
                let sway = sin(t * (0.5 + spd) + Double(i)) * (8 + windFactor(wind) * 10)
                let r = (1.0 + strength * 2.2 + hash01(i, 3) * 1.2) * sizeScale
                let x = startX + sway
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: yNorm * h - r, width: r * 2, height: r * 2)),
                         with: .color(.white.opacity(alpha)))
            }
        }

        if flash > 0 {
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(flash)))
        }
    }
}
