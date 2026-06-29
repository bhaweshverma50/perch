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

    @ViewBuilder private var content: some View {
        switch effect {
        case .rain:    PrecipitationCanvas(kind: .rain, intensity: intensity, strength: strength, lightning: false, wind: windKph, windDir: windFromDegrees, reduce: reduceMotion)
        case .thunder: PrecipitationCanvas(kind: .rain, intensity: intensity, strength: strength, lightning: true,  wind: windKph, windDir: windFromDegrees, reduce: reduceMotion)
        case .snow:    PrecipitationCanvas(kind: .snow, intensity: intensity, strength: strength, lightning: false, wind: windKph, windDir: windFromDegrees, reduce: reduceMotion)
        case .clouds:  CloudsBackdrop(intensity: intensity, wind: windKph, reduce: reduceMotion)
        case .sun:     SunBackdrop(intensity: intensity, reduce: reduceMotion)
        case .fog:     FogBackdrop(intensity: intensity, wind: windKph, reduce: reduceMotion)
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

// MARK: - Clouds (wind-driven, depth-layered)

private struct CloudsBackdrop: View {
    let intensity: Double
    let wind: Double
    let reduce: Bool

    var body: some View {
        GeometryReader { geo in
            if reduce {
                clouds(at: 0.3, in: geo.size)
            } else {
                TimelineView(.animation) { tl in
                    clouds(at: tl.date.timeIntervalSinceReferenceDate, in: geo.size)
                }
            }
        }
    }

    private func clouds(at t: TimeInterval, in size: CGSize) -> some View {
        let n = 6
        let drift = windFactor(wind)
        return ZStack {
            ForEach(0..<n, id: \.self) { i in
                let depth = hash01(i, 6)                       // 0 far … 1 near
                let speed = (0.014 + hash01(i, 1) * 0.02) * drift * (0.5 + depth)
                let span = size.width + 320
                let x = (hash01(i, 0) * span + t * speed * span)
                    .truncatingRemainder(dividingBy: span) - 160
                let y = (0.08 + hash01(i, 2) * 0.6) * size.height
                Ellipse()
                    .fill(.white.opacity((0.06 + depth * 0.12) * intensity))
                    .frame(width: (130 + hash01(i, 4) * 170) * (0.6 + depth * 0.7),
                           height: (55 + hash01(i, 5) * 50) * (0.6 + depth * 0.7))
                    .blur(radius: 26 - depth * 12)            // far blurrier → depth
                    .position(x: x, y: y)
            }
        }
    }
}

// MARK: - Sun (soft glow + god-rays + breathing disc)

private struct SunBackdrop: View {
    let intensity: Double
    let reduce: Bool

    var body: some View {
        GeometryReader { geo in
            let c = CGPoint(x: geo.size.width * 0.86, y: geo.size.height * 0.18)
            if reduce {
                sun(at: 0, center: c, size: geo.size)
            } else {
                TimelineView(.animation) { tl in
                    sun(at: tl.date.timeIntervalSinceReferenceDate, center: c, size: geo.size)
                }
            }
        }
    }

    private let warm = Color(red: 1.0, green: 0.80, blue: 0.42)

    private func sun(at t: TimeInterval, center c: CGPoint, size: CGSize) -> some View {
        let breathe = 1 + sin(t * 0.5) * 0.05
        return ZStack {
            // Soft ambient warm wash from the corner.
            RadialGradient(colors: [warm.opacity(0.26 * intensity), .clear],
                           center: .init(x: 0.86, y: 0.18), startRadius: 6, endRadius: size.height * 1.25)
            // Wide, very soft god-rays (blurred gradient wedges) — gentle, not spiky.
            ForEach(0..<4, id: \.self) { i in
                LinearGradient(colors: [warm.opacity(0.07 * intensity), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(width: 34, height: size.height * 1.4)
                    .blur(radius: 12)
                    .rotationEffect(.degrees(Double(i) * 48 - 24 + sin(t * 0.2 + Double(i)) * 4))
                    .position(c)
            }
            // Soft sun disc: a blurred halo + a brighter core, gently breathing.
            Circle().fill(warm.opacity(0.5 * intensity))
                .frame(width: 46 * breathe, height: 46 * breathe).blur(radius: 12).position(c)
            Circle().fill(warm.opacity(0.7 * intensity))
                .frame(width: 22 * breathe, height: 22 * breathe).blur(radius: 3).position(c)
        }
    }
}

// MARK: - Fog

private struct FogBackdrop: View {
    let intensity: Double
    let wind: Double
    let reduce: Bool

    var body: some View {
        GeometryReader { geo in
            if reduce {
                bands(at: 0.2, in: geo.size)
            } else {
                TimelineView(.animation) { tl in
                    bands(at: tl.date.timeIntervalSinceReferenceDate, in: geo.size)
                }
            }
        }
    }

    private func bands(at t: TimeInterval, in size: CGSize) -> some View {
        let drift = windFactor(wind)
        return ZStack {
            ForEach(0..<4, id: \.self) { i in
                let depth = hash01(i, 6)
                let speed = (0.012 + hash01(i, 1) * 0.018) * drift * (0.5 + depth)
                let span = size.width + 200
                let x = (hash01(i, 0) * span + t * speed * span)
                    .truncatingRemainder(dividingBy: span) - 100
                let y = (0.18 + Double(i) * 0.22) * size.height
                Capsule()
                    .fill(.white.opacity((0.06 + depth * 0.07) * intensity))
                    .frame(width: size.width, height: 46)
                    .blur(radius: 28 - depth * 10)
                    .position(x: x, y: y)
            }
        }
    }
}
