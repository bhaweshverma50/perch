import SwiftUI

/// Animated weather backdrop drawn BEHIND the expanded island content. Subtle by
/// design — it sits under the rail + modules, so opacity stays low and content stays
/// readable. Particle effects (rain/snow) are a Canvas driven off a TimelineView clock;
/// clouds/sun/fog are drifting shapes/gradients. Honors Reduce Motion (a calm static
/// frame, no per-frame churn). `intensity` (0…1) scales particle density + opacity.
struct WeatherBackdrop: View {
    let effect: WeatherEffect
    let intensity: Double
    let isDay: Bool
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
        case .rain:    PrecipitationCanvas(kind: .rain, intensity: intensity, lightning: false, reduce: reduceMotion)
        case .thunder: PrecipitationCanvas(kind: .rain, intensity: intensity, lightning: true,  reduce: reduceMotion)
        case .snow:    PrecipitationCanvas(kind: .snow, intensity: intensity, lightning: false, reduce: reduceMotion)
        case .clouds:  CloudsBackdrop(intensity: intensity, reduce: reduceMotion)
        case .sun:     SunBackdrop(intensity: intensity, reduce: reduceMotion)
        case .fog:     FogBackdrop(intensity: intensity, reduce: reduceMotion)
        }
    }
}

// MARK: - Deterministic hash noise (no stored RNG, no Date in state)

/// Stable pseudo-random 0…1 from an index + salt — classic fract(sin) hash. Lets every
/// particle derive its lane/speed/phase without storing an RNG, so frames are pure.
private func hash01(_ i: Int, _ salt: Int) -> Double {
    let x = sin(Double(i) * 12.9898 + Double(salt) * 78.233) * 43758.5453
    return x - floor(x)
}

// MARK: - Rain / snow / thunder

private struct PrecipitationCanvas: View {
    enum Kind { case rain, snow }
    let kind: Kind
    let intensity: Double
    let lightning: Bool
    let reduce: Bool

    private var count: Int {
        Int(Double(kind == .rain ? 80 : 50) * max(0, min(1, intensity)))
    }

    var body: some View {
        if reduce {
            Canvas { ctx, size in draw(&ctx, size: size, t: 0.4, flash: 0) }
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { tl in
                let t = tl.date.timeIntervalSinceReferenceDate
                Canvas { ctx, size in draw(&ctx, size: size, t: t, flash: flashOpacity(t)) }
            }
        }
    }

    /// Lightning: a quick bright flash a few seconds apart.
    private func flashOpacity(_ t: TimeInterval) -> Double {
        guard lightning else { return 0 }
        let cycle = t.truncatingRemainder(dividingBy: 6.5)
        if cycle < 0.08 { return 0.35 * intensity }
        if cycle < 0.20 { return 0.16 * intensity }   // dim afterglow
        return 0
    }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize, t: TimeInterval, flash: Double) {
        let w = size.width, h = size.height
        let alpha = (kind == .rain ? 0.32 : 0.5) * max(0, min(1, intensity))

        for i in 0..<count {
            let lane = hash01(i, 0)
            let speed = 0.4 + hash01(i, 1) * 0.8                  // relative fall speed
            let phase = hash01(i, 2)
            let fall = (kind == .rain ? 0.55 : 0.14) * speed     // screens/sec
            let yNorm = (phase + t * fall).truncatingRemainder(dividingBy: 1.15) - 0.075
            let y = yNorm * h

            if kind == .rain {
                let x = lane * w + 8                              // slight diagonal lean handled by dx
                let len = 9 + hash01(i, 3) * 9
                var p = Path()
                p.move(to: CGPoint(x: x, y: y))
                p.addLine(to: CGPoint(x: x - 3, y: y + len))     // leaning streak
                ctx.stroke(p, with: .color(.white.opacity(alpha)), lineWidth: 1.1)
                // Bounce/splash near the bottom edge.
                if y > h - 12 && y < h {
                    let s = 2.2 + hash01(i, 4) * 1.5
                    ctx.stroke(Path(ellipseIn: CGRect(x: x - 3 - s, y: h - 2, width: s * 2, height: s)),
                               with: .color(.white.opacity(alpha * 0.5)), lineWidth: 0.8)
                }
            } else {
                let sway = sin(t * (0.6 + speed) + Double(i)) * 10
                let x = lane * w + sway
                let r = 1.4 + hash01(i, 3) * 2.0
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                         with: .color(.white.opacity(alpha)))
            }
        }

        if flash > 0 {
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(flash)))
        }
    }
}

// MARK: - Clouds

private struct CloudsBackdrop: View {
    let intensity: Double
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
        let n = 3
        return ZStack {
            ForEach(0..<n, id: \.self) { i in
                let speed = 0.012 + hash01(i, 1) * 0.02
                let span = size.width + 220
                let x = (hash01(i, 0) * span + t * speed * span)
                    .truncatingRemainder(dividingBy: span) - 110
                let y = (0.15 + hash01(i, 2) * 0.55) * size.height
                Ellipse()
                    .fill(.white.opacity((0.05 + hash01(i, 3) * 0.05) * intensity))
                    .frame(width: 150 + hash01(i, 4) * 120, height: 60 + hash01(i, 5) * 40)
                    .blur(radius: 24)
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
            let center = CGPoint(x: geo.size.width * 0.82, y: geo.size.height * 0.22)
            ZStack {
                RadialGradient(colors: [Color(red: 1.0, green: 0.78, blue: 0.35).opacity(0.32 * intensity), .clear],
                               center: .init(x: 0.82, y: 0.22), startRadius: 4, endRadius: geo.size.height * 1.1)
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
            ForEach(0..<8, id: \.self) { i in
                Capsule()
                    .fill(Color(red: 1.0, green: 0.82, blue: 0.4).opacity(0.10 * intensity))
                    .frame(width: 3, height: 60)
                    .offset(y: -42)
                    .rotationEffect(.degrees(Double(i) / 8 * 360 + t * 6))
            }
        }
        .position(center)
    }
}

// MARK: - Fog

private struct FogBackdrop: View {
    let intensity: Double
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
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                let speed = 0.01 + hash01(i, 1) * 0.015
                let span = size.width + 160
                let x = (hash01(i, 0) * span + t * speed * span)
                    .truncatingRemainder(dividingBy: span) - 80
                let y = (0.25 + Double(i) * 0.25) * size.height
                Capsule()
                    .fill(.white.opacity(0.06 * intensity))
                    .frame(width: size.width * 0.9, height: 40)
                    .blur(radius: 26)
                    .position(x: x, y: y)
            }
        }
    }
}
