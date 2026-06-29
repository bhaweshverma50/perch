import SwiftUI

/// Coarse time-of-day bucket for the sky palette. Derived from the API's day/night
/// plus the local hour (dawn/dusk warmth only when it's day).
enum TimeOfDay { case dawn, day, dusk, night
    static func resolve(isDay: Bool, hour: Int) -> TimeOfDay {
        guard isDay else { return .night }
        if hour < 8 { return .dawn }
        if hour >= 17 { return .dusk }
        return .day
    }
}

/// The sky's colours for a condition + time of day. Tones are kept DEEP so the dark
/// island UI (white text) stays readable while the mood still reads as "clear/storm/…".
/// Pure → unit-testable.
struct WeatherSkyPalette: Equatable {
    var top: Color
    var bottom: Color
    var light: Color
    var lightOpacity: Double        // 0 → no sun/moon
    var cloud: Color
    var cloudOpacity: Double         // 0 → no sky clouds
    var cloudDark: Bool              // storm clouds sit lower + darker

    static func make(_ condition: WeatherCondition, _ time: TimeOfDay) -> WeatherSkyPalette {
        let warmSun = Color(red: 1.0, green: 0.93, blue: 0.78)
        let dawnSun = Color(red: 1.0, green: 0.82, blue: 0.55)
        let duskSun = Color(red: 1.0, green: 0.62, blue: 0.44)
        let moon = Color(red: 0.82, green: 0.88, blue: 1.0)
        let white = Color(red: 0.93, green: 0.96, blue: 1.0)

        func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }

        // Deep tones — the sky reads as a moody upper band over the black island, so
        // white text stays crisp instead of washing out on a light slab.
        switch condition {
        case .clear, .partlyCloudy:
            let cloudy = condition == .partlyCloudy
            var p: WeatherSkyPalette
            switch time {
            case .day:
                p = .init(top: rgb(0.05, 0.13, 0.27), bottom: rgb(0.11, 0.26, 0.44),
                          light: warmSun, lightOpacity: 0.55, cloud: white, cloudOpacity: 0, cloudDark: false)
            case .dawn:
                p = .init(top: rgb(0.10, 0.11, 0.26), bottom: rgb(0.52, 0.28, 0.22),
                          light: dawnSun, lightOpacity: 0.5, cloud: rgb(0.9, 0.78, 0.74), cloudOpacity: 0, cloudDark: false)
            case .dusk:
                p = .init(top: rgb(0.09, 0.07, 0.20), bottom: rgb(0.46, 0.20, 0.21),
                          light: duskSun, lightOpacity: 0.5, cloud: rgb(0.85, 0.62, 0.62), cloudOpacity: 0, cloudDark: false)
            case .night:
                p = .init(top: rgb(0.02, 0.04, 0.11), bottom: rgb(0.06, 0.10, 0.22),
                          light: moon, lightOpacity: 0.35, cloud: rgb(0.5, 0.56, 0.70), cloudOpacity: 0, cloudDark: false)
            }
            if cloudy { p.cloudOpacity = (time == .night) ? 0.4 : 0.5 }
            return p

        case .cloudy:
            return .init(top: rgb(0.10, 0.12, 0.15), bottom: rgb(0.18, 0.21, 0.26),
                         light: .clear, lightOpacity: 0, cloud: rgb(0.48, 0.53, 0.61), cloudOpacity: 0.55, cloudDark: false)
        case .drizzle:
            return .init(top: rgb(0.08, 0.10, 0.13), bottom: rgb(0.15, 0.19, 0.24),
                         light: .clear, lightOpacity: 0, cloud: rgb(0.38, 0.44, 0.52), cloudOpacity: 0.55, cloudDark: true)
        case .rain:
            return .init(top: rgb(0.05, 0.07, 0.10), bottom: rgb(0.11, 0.15, 0.20),
                         light: .clear, lightOpacity: 0, cloud: rgb(0.24, 0.29, 0.37), cloudOpacity: 0.62, cloudDark: true)
        case .thunder:
            return .init(top: rgb(0.03, 0.04, 0.06), bottom: rgb(0.08, 0.10, 0.14),
                         light: .clear, lightOpacity: 0, cloud: rgb(0.14, 0.17, 0.23), cloudOpacity: 0.7, cloudDark: true)
        case .snow:
            return .init(top: rgb(0.12, 0.15, 0.20), bottom: rgb(0.22, 0.28, 0.35),
                         light: moon, lightOpacity: time == .night ? 0.22 : 0.16, cloud: rgb(0.72, 0.78, 0.88), cloudOpacity: 0.5, cloudDark: false)
        case .fog:
            return .init(top: rgb(0.11, 0.13, 0.16), bottom: rgb(0.20, 0.23, 0.27),
                         light: .clear, lightOpacity: 0, cloud: rgb(0.52, 0.57, 0.63), cloudOpacity: 0.55, cloudDark: false)
        }
    }
}

/// The ambient weather sky behind the open island: a vertical gradient, a soft
/// sun/moon glow in the top-right, and slow drifting cloud masses tinted by the
/// palette. Sits BEHIND content; deep tones keep text readable.
struct WeatherSky: View {
    let condition: WeatherCondition
    let time: TimeOfDay
    var intensity: Double = 1
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let p = WeatherSkyPalette.make(condition, time)
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: [p.top, p.bottom], startPoint: .top, endPoint: .bottom)

                if p.lightOpacity > 0 {
                    // Sun/moon sits a little lower so the top black-fade doesn't kill it.
                    let c = CGPoint(x: geo.size.width * 0.85, y: geo.size.height * 0.34)
                    RadialGradient(colors: [p.light.opacity(p.lightOpacity), .clear],
                                   center: .init(x: 0.85, y: 0.34), startRadius: 4, endRadius: geo.size.height * 1.2)
                    Circle().fill(p.light.opacity(p.lightOpacity))
                        .frame(width: 54, height: 54).blur(radius: 16).position(c)
                    Circle().fill(p.light.opacity(min(1, p.lightOpacity + 0.25)))
                        .frame(width: 26, height: 26).blur(radius: 3).position(c)
                }

                if p.cloudOpacity > 0 {
                    SkyClouds(tint: p.cloud, opacity: p.cloudOpacity * intensity, dark: p.cloudDark, reduce: reduce)
                }
            }
        }
        // A sky BAND up top, fading to black toward the bottom where the content sits —
        // so it reads as moody sky above the cards, not a flat slab over everything. The
        // very top stays black so the notch cutout + rounded fillets blend in.
        .mask(
            LinearGradient(stops: [
                .init(color: .clear, location: 0.0),
                .init(color: .clear, location: 0.06),
                .init(color: .white, location: 0.24),
                .init(color: .white, location: 0.50),
                .init(color: .white.opacity(0.12), location: 0.86),
                .init(color: .clear, location: 1.0),
            ], startPoint: .top, endPoint: .bottom)
        )
    }
}

/// Soft cloud masses for the sky layer (distinct from the rain/snow particles). Storm
/// clouds (`dark`) sit lower and heavier; fair-weather clouds float higher + lighter.
private struct SkyClouds: View {
    let tint: Color
    let opacity: Double
    let dark: Bool
    let reduce: Bool

    private func hash(_ i: Int, _ s: Int) -> Double {
        let x = sin(Double(i) * 12.9898 + Double(s) * 78.233) * 43758.5453
        return x - floor(x)
    }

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
        let n = dark ? 5 : 4
        return ZStack {
            ForEach(0..<n, id: \.self) { i in
                let depth = hash(i, 6)
                let speed = (0.01 + hash(i, 1) * 0.016) * (0.5 + depth)
                let span = size.width + 360
                let x = (hash(i, 0) * span + t * speed * span).truncatingRemainder(dividingBy: span) - 180
                // Storm clouds hug the top; fair clouds spread.
                let y = (dark ? 0.06 + hash(i, 2) * 0.4 : 0.10 + hash(i, 2) * 0.55) * size.height
                Ellipse()
                    .fill(tint.opacity((0.5 + depth * 0.5) * opacity))
                    .frame(width: (180 + hash(i, 4) * 200) * (0.6 + depth * 0.7),
                           height: (70 + hash(i, 5) * 60) * (0.6 + depth * 0.7))
                    .blur(radius: 30 - depth * 12)
                    .position(x: x, y: y)
            }
        }
    }
}
