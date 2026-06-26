import SwiftUI
import AppKit

/// A lightweight, illustrative notch pinned atop each settings panel — it shows that
/// section's notch state and reflects a few of its live toggles ("better than
/// boring.notch"). Pure presentation: skeleton blocks + SF Symbols + a couple of
/// accent touches. It deliberately does NOT instantiate the real notch/media/HUD
/// views or models, so it stays cheap and can't drift into a second source of truth.
struct SettingsNotchPreview: View {
    let section: SettingsTab
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(spacing: 11) {
            notch
            Text(caption)
                .font(.system(size: 9, weight: .bold))
                .tracking(2)
                .textCase(.uppercase)
                .foregroundStyle(Island.tertiary)
        }
        .padding(.top, 4)
    }

    // MARK: - The notch shell

    /// A black bar hanging from the top: top edge flush, bottom corners rounded.
    private var notch: some View {
        interior
            .frame(width: 300, height: height)
            .background(Color.black)
            .clipShape(BottomRoundedRect(radius: 22))
            .overlay(
                BottomRoundedRect(radius: 22)
                    .strokeBorder(Island.hairline, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.55), radius: 14, y: 8)
    }

    /// Per-section interior height (the hull grows with content).
    private var height: CGFloat {
        switch section {
        case .appearance:                              return 72
        case .media:                                   return 92
        case .calendar:                                return 76
        case .huds:                                    return 60
        case .battery:                                 return 56
        case .shelf:                                   return 84
        case .weather:                                 return 72
        case .general, .shortcuts, .advanced, .about:  return 46
        }
    }

    /// The caption shown under the notch, per section.
    private var caption: String {
        switch section {
        case .appearance:                              return "Live activity"
        case .media:                                   return "Media player"
        case .calendar:                                return "Today"
        case .huds:                                    return "Volume HUD"
        case .battery:                                 return "Battery"
        case .shelf:                                   return "Shelf"
        case .weather:                                 return "Weather"
        case .general, .shortcuts, .advanced, .about:  return "Perch"
        }
    }

    // MARK: - Per-section interiors

    @ViewBuilder
    private var interior: some View {
        switch section {
        case .appearance:                              liveActivity
        case .media:                                   mediaPlayer
        case .calendar:                                today
        case .huds:                                    volumeHUD
        case .battery:                                 battery
        case .shelf:                                   shelf
        case .weather:                                 weatherPreview
        case .general, .shortcuts, .advanced, .about:  idle
        }
    }

    // .weather — a condition glyph + a temperature/condition skeleton.
    private var weatherPreview: some View {
        HStack(spacing: 10) {
            Image(systemName: "cloud.sun.fill")
                .font(.system(size: 24))
                .symbolRenderingMode(.multicolor)
            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 3).fill(Island.surface).frame(width: 48, height: 12)
                RoundedRectangle(cornerRadius: 2).fill(Island.surface).frame(width: 32, height: 7)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
    }

    // .appearance — "Live activity": art + skeleton lines + progress + spectrogram.
    private var liveActivity: some View {
        HStack(spacing: 11) {
            albumArt
            VStack(alignment: .leading, spacing: 6) {
                skeletonLine(width: 96, opacity: 0.8)
                skeletonLine(width: 60, opacity: 0.3)
                progressBar(fraction: 0.42)
            }
            Spacer(minLength: 0)
            Spectrogram(coloured: settings.colouredSpectrogram)
                .frame(width: 26, height: 22)
        }
        .padding(.horizontal, 16)
    }

    // .media — "Media player": art + skeleton + progress, then transport controls.
    private var mediaPlayer: some View {
        VStack(spacing: 10) {
            HStack(spacing: 11) {
                albumArt
                VStack(alignment: .leading, spacing: 6) {
                    skeletonLine(width: 120, opacity: 0.8)
                    skeletonLine(width: 78, opacity: 0.3)
                    progressBar(fraction: 0.42)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 20) {
                transport("shuffle", size: 11)
                transport("backward.fill", size: 13)
                transport("playpause.fill", size: 16)
                transport("forward.fill", size: 13)
                transport("heart", size: 11)
            }
        }
        .padding(.horizontal, 16)
    }

    // .calendar — "Today": date block + two event lines.
    private var today: some View {
        HStack(spacing: 13) {
            VStack(spacing: 0) {
                Text("24")
                    .font(.system(size: 21, weight: .heavy))
                    .foregroundStyle(.white)
                Text("TUE")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Island.accent)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    Circle().fill(Island.accent).frame(width: 6, height: 6)
                    skeletonLine(width: 130, opacity: 0.7)
                }
                HStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .strokeBorder(Color(red: 0.2, green: 0.84, blue: 0.29), lineWidth: 1.4)
                        .frame(width: 6, height: 6)
                    skeletonLine(width: 100, opacity: 0.7)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
    }

    // .huds — "Volume HUD": speaker + track w/ fill + optional percent.
    private var volumeHUD: some View {
        HStack(spacing: 11) {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 14))
                .foregroundStyle(.white)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.16))
                    Capsule()
                        .fill(settings.hudTintAccent ? Island.accent : Color.white)
                        .frame(width: geo.size.width * 0.43)
                }
            }
            .frame(height: 6)
            if settings.hudClosedPercent {
                Text("43%")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 16)
    }

    // .battery — "Battery": glyph + optional percent.
    private var battery: some View {
        HStack(spacing: 8) {
            Image(systemName: "battery.75")
                .font(.system(size: 15))
                .foregroundStyle(.white)
            if settings.batteryPercentage {
                Text("76%")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 16)
    }

    // .shelf — "Shelf": two dashed drop zones (AirDrop + Drop files).
    private var shelf: some View {
        HStack(spacing: 10) {
            dropZone(symbol: "square.and.arrow.up", label: "AirDrop")
                .frame(width: 70)
            dropZone(symbol: "arrow.down.to.line", label: "Drop files")
                .frame(maxWidth: .infinity)
        }
        .frame(height: 56)
        .padding(.horizontal, 16)
    }

    // .general/.shortcuts/.advanced/.about — "Perch": idle face (two eyes) or a bare
    // bar. Mirrors the live notch face (eyes only, no mouth).
    @ViewBuilder
    private var idle: some View {
        if settings.idleFaceEnabled {
            let c = settings.activeCharacter
            let color = previewColor(c)
            if c.engine == .text {
                // Kaomoji characters: show the idle frame (face + arms as glyphs).
                Text(c.frame(for: .idle))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: 260)
            } else {
                // Parametric eyes; spacing tracks the live "Eye spacing" slider (scaled to
                // this mini notch — 26pt here ≈ the 56pt default live).
                HStack(spacing: settings.idleFaceEyeGap * (26.0 / 56.0)) {
                    Capsule().fill(color).frame(width: 9, height: 11)
                    Capsule().fill(color).frame(width: 9, height: 11)
                }
            }
        } else {
            Color.clear
        }
    }

    /// Mirror IdleFace's colour resolution so the preview matches the live notch.
    private func previewColor(_ c: Character) -> Color {
        switch settings.idleFaceColor {
        case .character: return c.colorHex(for: .idle).flatMap(Color.hexOrNil) ?? .white
        case .accent:    return Island.accent
        default:         return settings.idleFaceColor.hex.flatMap(Color.hexOrNil) ?? .white
        }
    }

    // MARK: - Shared building blocks

    private var albumArt: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(LinearGradient(
                colors: [
                    Color(red: 1.0, green: 0.55, blue: 0.2),   // orange
                    Color(red: 0.95, green: 0.3, blue: 0.55),  // pink
                    Color(red: 0.55, green: 0.3, blue: 0.85),  // purple
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            .frame(width: 38, height: 38)
    }

    private func skeletonLine(width: CGFloat, opacity: Double) -> some View {
        Capsule()
            .fill(Color.white.opacity(opacity))
            .frame(width: width, height: 6)
    }

    private func progressBar(fraction: CGFloat) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(Island.accent).frame(width: geo.size.width * fraction)
            }
        }
        .frame(width: 120, height: 3)
    }

    private func transport(_ symbol: String, size: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.85))
    }

    private func dropZone(symbol: String, label: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.5))
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(Island.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    Color.white.opacity(0.22),
                    style: StrokeStyle(lineWidth: 1.4, dash: [4])
                )
        )
    }
}

// MARK: - Spectrogram

/// Five static bars; tinted with the live accent when "Coloured spectrogram" is on,
/// otherwise a flat translucent white. Static by design — no `Date()`-driven motion
/// (keeps it deterministic and Reduce-Motion-safe for free).
private struct Spectrogram: View {
    let coloured: Bool
    private let heights: [CGFloat] = [0.45, 0.9, 0.6, 1.0, 0.5]

    var body: some View {
        HStack(alignment: .bottom, spacing: 2.5) {
            ForEach(heights.indices, id: \.self) { i in
                Capsule()
                    .fill(coloured ? Island.accent : Color.white.opacity(0.6))
                    .frame(width: 2.5, height: max(3, 22 * heights[i]))
            }
        }
    }
}

// MARK: - Shapes

/// A rectangle with only its two BOTTOM corners rounded — the notch hangs flush off
/// the top edge of the preview, just like the real one hugs the bezel.
private struct BottomRoundedRect: InsettableShape {
    var radius: CGFloat
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        let radius = min(self.radius, min(r.width, r.height) / 2)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - radius))
        p.addArc(
            center: CGPoint(x: r.maxX - radius, y: r.maxY - radius),
            radius: radius, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false
        )
        p.addLine(to: CGPoint(x: r.minX + radius, y: r.maxY))
        p.addArc(
            center: CGPoint(x: r.minX + radius, y: r.maxY - radius),
            radius: radius, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false
        )
        p.closeSubpath()
        return p
    }

    func inset(by amount: CGFloat) -> some InsettableShape {
        var copy = self
        copy.inset += amount
        return copy
    }
}

// The idle face is eyes only (no mouth). `HappyEyeArc` (the hover smile-eye) lives in
// `IdleFace.swift`; this static reference shows the resting open eyes.
