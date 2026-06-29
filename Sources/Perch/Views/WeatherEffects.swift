import SwiftUI

/// Animated weather backdrop drawn behind the open island. Particle effects (rain/snow)
/// are a Canvas driven off a TimelineView clock with a fake-but-convincing physics feel
/// — rain falls and SPLASHES off the bottom edge with a bounce; snow drifts. Clouds/fog
/// drift at a speed set by the wind; sun glows + casts rotating rays. `intensity` (0…1)
/// scales density + opacity. Honors Reduce Motion (a calm static frame, no churn).
struct WeatherBackdrop: View {
    let effect: WeatherEffect
    let intensity: Double
    let isDay: Bool
    var windKph: Double = 0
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
        case .rain:    PrecipitationCanvas(kind: .rain, intensity: intensity, lightning: false, wind: windKph, reduce: reduceMotion)
        case .thunder: PrecipitationCanvas(kind: .rain, intensity: intensity, lightning: true,  wind: windKph, reduce: reduceMotion)
        case .snow:    PrecipitationCanvas(kind: .snow, intensity: intensity, lightning: false, wind: windKph, reduce: reduceMotion)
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

/// Wind 0…~40 km/h → a drift multiplier ~0.4…1.6.
private func windFactor(_ wind: Double) -> Double { 0.4 + min(max(wind, 0), 40) / 33 }

// MARK: - Rain / snow / thunder

private struct PrecipitationCanvas: View {
    enum Kind { case rain, snow }
    let kind: Kind
    let intensity: Double
    let lightning: Bool
    let wind: Double
    let reduce: Bool

    private var count: Int {
        let base = kind == .rain ? 50.0 : 35.0
        return Int(base + base * max(0, min(1, intensity)))   // calm ≈ 1.5×base, lively ≈ 2×
    }

    var body: some View {
        if reduce {
            Canvas { ctx, size in draw(&ctx, size: size, t: 0.4, flash: 0) }
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: false)) { tl in
                let t = tl.date.timeIntervalSinceReferenceDate
                Canvas { ctx, size in draw(&ctx, size: size, t: t, flash: flashOpacity(t)) }
            }
        }
    }

    private func flashOpacity(_ t: TimeInterval) -> Double {
        guard lightning else { return 0 }
        let cycle = t.truncatingRemainder(dividingBy: 5.5)
        if cycle < 0.06 { return 0.5 * intensity }
        if cycle < 0.14 { return 0.22 * intensity }   // afterglow
        if cycle < 0.20 { return 0.30 * intensity }   // double-strike
        return 0
    }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize, t: TimeInterval, flash: Double) {
        let w = size.width, h = size.height
        let lean: CGFloat = kind == .rain ? CGFloat(2 + windFactor(wind) * 3) : 0
        let alpha = (kind == .rain ? 0.42 : 0.6) * (0.6 + 0.4 * max(0, min(1, intensity)))

        for i in 0..<count {
            let lane = hash01(i, 0)
            let x = lane * w
            let speed = 0.7 + hash01(i, 1) * 0.6

            if kind == .rain {
                // One cycle = fall (0…1) then splash (1…1.3).
                let fall = 0.85 * speed
                let cyc = (hash01(i, 2) + t * fall).truncatingRemainder(dividingBy: 1.3)
                if cyc <= 1.0 {
                    let y = cyc * (h + 6)
                    let len = 10 + hash01(i, 3) * 10
                    var p = Path()
                    p.move(to: CGPoint(x: x + lean, y: y))
                    p.addLine(to: CGPoint(x: x, y: y + len))
                    ctx.stroke(p, with: .color(.white.opacity(alpha)), lineWidth: 1.2)
                } else {
                    // Collision with the bottom edge: an expanding ring + two bounce drops.
                    let sp = (cyc - 1.0) / 0.3                  // 0…1 through the splash
                    let r = CGFloat(sp) * 7
                    ctx.stroke(Path(ellipseIn: CGRect(x: x - r, y: h - r * 0.5, width: r * 2, height: r)),
                               with: .color(.white.opacity(alpha * (1 - sp) * 0.8)), lineWidth: 1)
                    let by = h - sin(sp * .pi) * 10
                    for dx in [-3.5, 3.5] {
                        ctx.fill(Path(ellipseIn: CGRect(x: x + dx - 0.9, y: by - 0.9, width: 1.8, height: 1.8)),
                                 with: .color(.white.opacity(alpha * (1 - sp))))
                    }
                }
            } else {
                let fall = 0.16 * speed
                let yNorm = (hash01(i, 2) + t * fall).truncatingRemainder(dividingBy: 1.1) - 0.05
                let sway = sin(t * (0.5 + speed) + Double(i)) * (8 + windFactor(wind) * 10)
                let r = 1.6 + hash01(i, 3) * 2.4
                ctx.fill(Path(ellipseIn: CGRect(x: x + sway - r, y: yNorm * h - r, width: r * 2, height: r * 2)),
                         with: .color(.white.opacity(alpha)))
            }
        }

        if flash > 0 {
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(flash)))
        }
    }
}

// MARK: - Clouds (wind-driven)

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
        let n = 5
        let drift = windFactor(wind)
        return ZStack {
            ForEach(0..<n, id: \.self) { i in
                let speed = (0.018 + hash01(i, 1) * 0.022) * drift
                let span = size.width + 280
                let x = (hash01(i, 0) * span + t * speed * span)
                    .truncatingRemainder(dividingBy: span) - 140
                let y = (0.10 + hash01(i, 2) * 0.6) * size.height
                Ellipse()
                    .fill(.white.opacity((0.10 + hash01(i, 3) * 0.08) * intensity))
                    .frame(width: 170 + hash01(i, 4) * 150, height: 70 + hash01(i, 5) * 50)
                    .blur(radius: 22)
                    .position(x: x, y: y)
            }
        }
    }
}

// MARK: - Sun

private struct SunBackdrop: View {
    let intensity: Double
    let reduce: Bool

    var body: some View {
        GeometryReader { geo in
            let center = CGPoint(x: geo.size.width * 0.84, y: geo.size.height * 0.2)
            ZStack {
                RadialGradient(colors: [Color(red: 1.0, green: 0.78, blue: 0.35).opacity(0.42 * intensity), .clear],
                               center: .init(x: 0.84, y: 0.2), startRadius: 4, endRadius: geo.size.height * 1.2)
                if reduce {
                    rays(at: 0, center: center)
                } else {
                    TimelineView(.animation) { tl in
                        rays(at: tl.date.timeIntervalSinceReferenceDate, center: center)
                    }
                }
            }
        }
    }

    private func rays(at t: TimeInterval, center: CGPoint) -> some View {
        ZStack {
            ForEach(0..<10, id: \.self) { i in
                Capsule()
                    .fill(Color(red: 1.0, green: 0.82, blue: 0.4).opacity(0.16 * intensity))
                    .frame(width: 3.5, height: 80)
                    .offset(y: -54)
                    .rotationEffect(.degrees(Double(i) / 10 * 360 + t * 7))
            }
        }
        .position(center)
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
                let speed = (0.012 + hash01(i, 1) * 0.018) * drift
                let span = size.width + 200
                let x = (hash01(i, 0) * span + t * speed * span)
                    .truncatingRemainder(dividingBy: span) - 100
                let y = (0.18 + Double(i) * 0.22) * size.height
                Capsule()
                    .fill(.white.opacity(0.10 * intensity))
                    .frame(width: size.width, height: 46)
                    .blur(radius: 24)
                    .position(x: x, y: y)
            }
        }
    }
}
