import SwiftUI

/// The compact live activity: album art hugging the notch's left shoulder, an EQ
/// visualizer on the right, and a marquee title line below the cutout. Appears on
/// its own when music plays — no hover required (HIG: compact reads as ONE piece
/// of information flanking the camera).
struct CompactNowPlaying: View {
    @ObservedObject var media: MediaBridge
    @ObservedObject var pomodoro: PomodoroModel
    @ObservedObject var hud: HUDMonitor
    let notchWidth: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                // Left wing — artwork against the shoulder (empty when the compact
                // hull was woken by a HUD event with no music).
                HStack {
                    Spacer()
                    if media.isPlaying {
                        ArtworkThumb(image: media.artwork, size: 24, corner: 6)
                    }
                }
                .padding(.trailing, 8)

                Color.clear.frame(width: notchWidth, height: 1)   // ← hardware notch

                // Right wing — EQ, plus the focus dot when a session runs (the glow
                // line yields the under-notch row to the marquee in compact).
                HStack(spacing: 0) {
                    if media.isPlaying {
                        EQBars(animating: true)
                            .padding(.leading, 8)
                    }
                    Spacer()
                    if pomodoro.isActive {
                        Circle().fill(Color.orange).frame(width: 6, height: 6)
                    }
                }
            }
            .frame(height: 30)
            .padding(.horizontal, 12)

            // Under-notch line, single slot: HUD (transient) > now-playing marquee.
            if let event = hud.event {
                HUDPill(event: event)
                    .frame(height: 16)
                    .transition(.opacity)
            } else {
                MarqueeText(text: marqueeText)
                    .frame(height: 16)
                    .padding(.horizontal, 26)
                    .id(marqueeText)   // recreate per track → scroll restarts cleanly
            }
        }
        .padding(.top, 1)
        .animation(.easeOut(duration: 0.15), value: hud.event)
    }

    private var marqueeText: String {
        media.trackArtist.isEmpty ? media.trackTitle : "\(media.trackTitle) — \(media.trackArtist)"
    }
}

/// Volume pill: icon + level track, centered under the notch for 1.6s per change.
struct HUDPill: View {
    let event: HUDEvent

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: event.muted || event.level == 0
                  ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.95))
                .frame(width: 14)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))
                Capsule().fill(.white.opacity(0.95))
                    .frame(width: 84 * CGFloat(event.muted ? 0 : event.level))
            }
            .frame(width: 84, height: 4)
        }
        .frame(width: 120, height: 16)
    }
}

/// Album art or a quiet placeholder, rounded.
struct ArtworkThumb: View {
    let image: NSImage?
    let size: CGFloat
    let corner: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: corner).fill(.white.opacity(0.08))
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.4))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner))
    }
}

/// Four dancing bars while playing; settles low when paused.
struct EQBars: View {
    var animating: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.09, paused: !animating)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<4, id: \.self) { bar in
                    Capsule()
                        .fill(.white.opacity(0.85))
                        .frame(width: 3, height: animating ? barHeight(t: t, bar: bar) : 4)
                }
            }
            .frame(height: 16, alignment: .bottom)
        }
    }

    private func barHeight(t: Double, bar: Int) -> CGFloat {
        // Per-bar frequency + phase offsets so they never move in lockstep.
        let phase = t * (5.0 + Double(bar) * 1.7) + Double(bar) * 1.3
        return 5 + 11 * CGFloat(abs(sin(phase)))
    }
}

/// One-line text that scrolls back and forth at ~30pt/s when it overflows, with
/// faded edges; centers statically when it fits.
struct MarqueeText: View {
    let text: String
    @State private var textWidth: CGFloat = 0
    @State private var offset: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let overflow = max(0, textWidth - geo.size.width)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .fixedSize()
                .background(
                    GeometryReader { tg in
                        Color.clear.onAppear { textWidth = tg.size.width }
                    }
                )
                .offset(x: offset)
                .frame(maxWidth: .infinity,
                       alignment: overflow > 0 ? .leading : .center)
                .onChange(of: textWidth) { _, _ in
                    guard overflow > 0 else { return }
                    withAnimation(.linear(duration: Double(overflow) / 30)
                        .repeatForever(autoreverses: true)
                        .delay(1.5)) {
                        offset = -overflow
                    }
                }
        }
        .clipped()
        .mask(
            LinearGradient(stops: [.init(color: .clear, location: 0),
                                   .init(color: .black, location: 0.06),
                                   .init(color: .black, location: 0.94),
                                   .init(color: .clear, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        )
    }
}
