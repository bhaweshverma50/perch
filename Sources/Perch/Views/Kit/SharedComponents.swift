import SwiftUI

// MARK: - BottomRoundedRect

/// A rectangle with only its two BOTTOM corners rounded — the notch hangs flush off
/// the top edge, just like the real one hugs the bezel. Shared across onboarding,
/// settings preview, and any future notch-shell mockups.
struct BottomRoundedRect: InsettableShape {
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

// MARK: - DemoSkeletonLine

/// A simple capsule skeleton line used in demo/preview contexts (onboarding, settings
/// notch preview). Width and opacity are configurable; height is fixed at 6pt.
struct DemoSkeletonLine: View {
    let width: CGFloat
    let opacity: Double

    var body: some View {
        Capsule()
            .fill(Color.white.opacity(opacity))
            .frame(width: width, height: 6)
    }
}

// MARK: - DemoProgressBar

/// A simple determinate progress bar: faint capsule track + colored fill, used in
/// demo/preview contexts (settings notch preview, onboarding HUD demo). Fixed width
/// and height.
struct DemoProgressBar: View {
    let fraction: CGFloat
    var width: CGFloat = 120
    var height: CGFloat = 3
    var fill: Color = Island.accent

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(fill).frame(width: geo.size.width * fraction)
            }
        }
        .frame(width: width, height: height)
    }
}

// MARK: - DemoAlbumArt

/// The standard orange→pink→purple gradient rectangle used as a stand-in album art
/// in demo/preview contexts. Consistent across onboarding and settings preview.
struct DemoAlbumArt: View {
    var size: CGFloat = 38

    var body: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(LinearGradient(
                colors: [
                    Color(red: 1.0, green: 0.55, blue: 0.2),
                    Color(red: 0.95, green: 0.3, blue: 0.55),
                    Color(red: 0.55, green: 0.3, blue: 0.85),
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            .frame(width: size, height: size)
    }
}

// MARK: - DemoDropZone

/// A dashed-border drop zone used in demo/preview contexts (settings shelf preview,
/// onboarding). Consistent styling: icon + label + dashed border.
struct DemoDropZone: View {
    let symbol: String
    let label: String

    var body: some View {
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
