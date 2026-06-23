import SwiftUI

/// A small Island-style progress affordance for future loading states (thumbnail
/// decode, OCR, etc.). Shares the `LevelTrack` capsule aesthetic from the volume/
/// brightness pills: a faint capsule track with a primary-tinted fill.
///
/// Determinate shows a fill at `fraction`; indeterminate sweeps a short pill back
/// and forth across the track (degrading to a still, centered pill under Reduce
/// Motion). Tokens only — no ad-hoc colors or sizes.
struct ProgressIndicator: View {
    enum Mode: Equatable {
        /// 0...1 fill.
        case determinate(Double)
        /// Looping sweep with no known endpoint.
        case indeterminate
    }

    var mode: Mode = .indeterminate
    var width: CGFloat = 96
    var height: CGFloat = 4

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.14))
            switch mode {
            case let .determinate(fraction):
                Capsule().fill(Island.primary)
                    .frame(width: width * min(1, max(0, fraction)))
                    .animation(.easeOut(duration: 0.16), value: fraction)
            case .indeterminate:
                IndeterminateFill(width: width)
            }
        }
        .frame(width: width, height: height)
        .accessibilityLabel(Text("Loading"))
    }
}

/// The sweeping pill for the indeterminate mode. A short segment slides from the
/// left edge to the right and loops; under Reduce Motion it sits still and centered
/// so vestibular-sensitive users still get a "busy" affordance without motion.
private struct IndeterminateFill: View {
    let width: CGFloat
    @State private var slid = false

    private var segment: CGFloat { width * 0.35 }
    private var animate: Bool { !Motion.reduceMotion }

    var body: some View {
        Capsule()
            .fill(Island.primary)
            .frame(width: segment)
            .offset(x: offset)
            .animation(
                animate ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : nil,
                value: slid
            )
            .onAppear { if animate { slid = true } }
    }

    private var offset: CGFloat {
        guard animate else { return (width - segment) / 2 }
        return slid ? width - segment : 0
    }
}
