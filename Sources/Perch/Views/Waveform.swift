import SwiftUI

/// A small simulated equalizer that suggests audio is playing, shown trailing the
/// HUD pill while music is live. Five accent-tinted capsules driven by a single
/// `TimelineView(.animation)`; each bar's height comes from a pure, deterministic
/// function of (index, time) so it reads as a lively reacting EQ without any real
/// audio capture.
///
/// ponytail: simulated EQ; real audio-reactivity = Core Audio output tap → vDSP FFT (deferred).
struct Waveform: View {
    /// The caller gates mounting on `media.isPlaying`, so when mounted we animate.
    /// `false` collapses to a flat minimal rest (defensive — keeps it simple).
    var playing: Bool = true

    static let barCount = 5
    private static let barWidth: CGFloat = 2.5
    private static let barSpacing: CGFloat = 2.5
    private static let maxHeight: CGFloat = 14

    var body: some View {
        Group {
            if Motion.reduceMotion {
                // Freeze at a static mid pattern — no motion for vestibular-sensitive users.
                bars { Self.staticHeight(index: $0) }
            } else if playing {
                TimelineView(.animation) { ctx in
                    let t = ctx.date.timeIntervalSinceReferenceDate
                    bars { Self.barHeight(index: $0, at: t) }
                }
            } else {
                bars { _ in 0.15 }   // flat rest when not playing
            }
        }
        .frame(height: Self.maxHeight)
    }

    private func bars(_ fraction: @escaping (Int) -> CGFloat) -> some View {
        HStack(alignment: .bottom, spacing: Self.barSpacing) {
            ForEach(0..<Self.barCount, id: \.self) { index in
                Capsule()
                    .fill(Island.accent)
                    .frame(width: Self.barWidth, height: Self.maxHeight * fraction(index))
            }
        }
        .frame(height: Self.maxHeight, alignment: .bottom)
    }

    /// Bar height in 0.15…1.0 for `index` at time `t`. Pure and deterministic — no
    /// `Date()`, no random — so it's unit-testable and seek-safe. Combines three sine
    /// terms at different frequencies plus a per-index phase so the columns rise and
    /// fall independently, like an EQ reacting to a mix of frequencies.
    static func barHeight(index: Int, at t: TimeInterval) -> CGFloat {
        let phase = Double(index) * 1.7
        let freq = 2.0 + Double(index) * 0.6   // taller bars cycle a touch faster
        let wave = 0.55
            + 0.30 * sin(t * freq + phase)
            + 0.20 * sin(t * (freq * 0.5) + phase * 1.3)
            + 0.10 * sin(t * (freq * 2.3) + phase * 0.7)
        return CGFloat(min(1.0, max(0.15, wave)))
    }

    /// The frozen pattern under Reduce Motion: a gentle, fixed peak-in-the-middle
    /// shape so it still reads as an EQ at rest.
    static func staticHeight(index: Int) -> CGFloat {
        let mids: [CGFloat] = [0.30, 0.55, 0.75, 0.55, 0.30]
        return mids[index % mids.count]
    }
}
