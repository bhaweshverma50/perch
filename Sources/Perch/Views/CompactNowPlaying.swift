import SwiftUI

/// The compact live activity: album art hugging the notch's left shoulder, an EQ
/// visualizer on the right, and a marquee title line below the cutout. Appears on
/// its own when music plays — no hover required (HIG: compact reads as ONE piece
/// of information flanking the camera).
///
/// The under-notch line is a single slot with a strict priority — HUD > charge >
/// marquee — and the marquee STAYS MOUNTED underneath transient pills so its
/// scroll position survives a volume tap.
struct CompactNowPlaying: View {
    @ObservedObject var media: MediaBridge
    @ObservedObject var pomodoro: PomodoroModel
    @ObservedObject var hud: HUDMonitor
    @ObservedObject var brightness: BrightnessController
    @ObservedObject var power: PowerMonitor
    @ObservedObject var avActivity: AVActivityMonitor
    let notchWidth: CGFloat
    var mediaPresent: Bool
    var artworkNS: Namespace.ID

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                // Left wing — artwork hugging the shoulder, with a soft album-art glow
                // behind it (empty when the compact hull was woken by a transient pill
                // with no music). Right-aligned so it kisses the notch's left edge.
                HStack {
                    Spacer()
                    if mediaPresent {
                        CompactArtwork(image: media.artwork, playing: media.isPlaying)
                            .matchedGeometryEffect(id: "media.art", in: artworkNS)
                    }
                }
                .padding(.trailing, 10)

                Color.clear.frame(width: notchWidth, height: 1)   // ← hardware notch

                // Right wing — EQ hugging the shoulder (mirrors the art's inset for a
                // balanced, symmetric frame around the cutout), with status dots
                // (focus / privacy) tucked at the far edge.
                HStack(spacing: 0) {
                    if mediaPresent {
                        EQBars(animating: media.isPlaying)
                            .padding(.leading, 10)
                    }
                    Spacer(minLength: 6)
                    HStack(spacing: 5) {
                        if pomodoro.isActive {
                            Circle().fill(Island.focus).frame(width: 6, height: 6)
                                .shadow(color: Island.focus.opacity(0.6), radius: 2)
                        }
                        PrivacyDots(mic: avActivity.micActive, cam: avActivity.camActive)
                    }
                }
            }
            .frame(height: 30)
            .padding(.horizontal, 12)

            // Under-notch line, single slot: transient pill > now-playing marquee.
            // Tall enough for the two-line volume/brightness pill; the marquee centers
            // within it.
            ZStack {
                if mediaPresent {
                    MarqueeText(text: marqueeText)
                        .padding(.horizontal, 26)
                        .opacity(transientPill == nil ? 1 : 0)
                        .id(marqueeText)   // recreate per track → scroll restarts cleanly
                }
                if let pill = transientPill {
                    pill.transition(pillTransition)
                }
            }
            .frame(height: 26)
            .animation(Motion.pillOut, value: hud.event)
            .animation(Motion.pillOut, value: brightness.event)
            .animation(Motion.pillOut, value: power.event)
        }
        .padding(.top, 1)
    }

    /// Enter on pillIn (a touch of bounce announces the HUD), exit on the calmer
    /// pillOut — its dedicated settle spring, matching the marquee cross-fade
    /// underneath. Reduce Motion drops the 6pt rise for a plain opacity cross-fade.
    private var pillTransition: AnyTransition {
        guard !Motion.reduceMotion else {
            return .opacity.animation(Motion.reduced)
        }
        return .asymmetric(
            insertion: .offset(y: -6).combined(with: .opacity).animation(Motion.pillIn),
            removal: .offset(y: -6).combined(with: .opacity).animation(Motion.pillOut))
    }

    /// Priority: brightness > volume > charge. A just-pressed brightness key wins
    /// over a lingering volume pill; both beat a plug event.
    private var transientPill: AnyView? {
        if let level = brightness.event {
            return AnyView(BrightnessPill(level: level, media: media))
        }
        if let event = hud.event {
            return AnyView(HUDPill(event: event, device: hud.device, media: media))
        }
        if let event = power.event { return AnyView(ChargePill(event: event)) }
        return nil
    }

    private var marqueeText: String {
        media.trackArtist.isEmpty ? media.trackTitle : "\(media.trackTitle) — \(media.trackArtist)"
    }
}

/// Volume pill: a two-line capsule — glyph + output-device name on top (so the user
/// knows WHICH device they're adjusting; boring.notch doesn't show this, Perch does),
/// then a FULL-WIDTH level track below. Centered under the notch for 1.6s per change.
///
/// Music-aware: while `media.isPlaying`, the pill grows album art on the leading edge
/// and a reactive `Waveform` on the trailing edge — so adjusting volume mid-song reads
/// as part of the now-playing surface. With nothing playing it's just glyph + bar + %.
struct HUDPill: View {
    let event: HUDEvent
    var device: HUDDevice?
    @ObservedObject var media: MediaBridge

    /// Fixed width so the bar reads as a true full-width track regardless of the
    /// device name's length. Narrows a touch when art + waveform flank it.
    private static let barWidthPlain: CGFloat = 158
    private static let barWidthPlaying: CGFloat = 120

    var body: some View {
        HUDPillShell(playing: media.isPlaying, artwork: media.artwork) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: speakerSymbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Island.primary)
                    if let device {
                        Image(systemName: device.icon)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Island.secondary)
                    }
                    Text(device?.name ?? "Volume")
                        .font(Island.micro)
                        .foregroundStyle(Island.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if AppSettings.shared.hudClosedPercent {
                        Spacer(minLength: 4)
                        Text("\(Int((event.muted ? 0 : event.level) * 100))%")
                            .font(Island.micro)
                            .foregroundStyle(Island.tertiary)
                    }
                }
                LevelTrack(fraction: event.muted ? 0 : CGFloat(event.level),
                           width: media.isPlaying ? Self.barWidthPlaying : Self.barWidthPlain)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
    }

    private var accessibilityText: String {
        let state = event.muted ? "Muted" : "Volume \(Int(event.level * 100)) percent"
        if let device { return "\(state), \(device.name)" }
        return state
    }

    private var speakerSymbol: String {
        if event.muted || event.level == 0 { return "speaker.slash.fill" }
        if event.level < 0.34 { return "speaker.wave.1.fill" }
        if event.level < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }
}

/// Brightness pill: structurally parallel to the volume pill (glyph + label on top,
/// FULL-WIDTH level track below) so the two read as one family under the notch. Same
/// music-aware rule — art leading, waveform trailing — while something is playing.
struct BrightnessPill: View {
    let level: Float
    @ObservedObject var media: MediaBridge

    var body: some View {
        // Single line (no device row) — two-line is ONLY for the volume pill, which
        // needs the output-device name on top. Brightness just gets a wide track.
        HUDPillShell(playing: media.isPlaying, artwork: media.artwork) {
            HStack(spacing: 8) {
                Image(systemName: level < 0.34 ? "sun.min" : "sun.max")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Island.primary)
                LevelTrack(fraction: CGFloat(level), width: 96)
                if AppSettings.shared.hudClosedPercent {
                    Text("\(Int(level * 100))%")
                        .font(Island.micro)
                        .foregroundStyle(Island.tertiary)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Brightness \(Int(level * 100)) percent"))
    }
}

/// Wraps a HUD pill's core (glyph + bar + %) with the music-aware flanks: album-art
/// thumb leading + a reactive `Waveform` trailing, shown ONLY while music plays. With
/// nothing playing it renders the core alone — `[glyph] [bar] [%]`, unchanged. Honors
/// `hudGlow` with a soft accent shadow behind the whole pill.
private struct HUDPillShell<Core: View>: View {
    let playing: Bool
    let artwork: NSImage?
    @ViewBuilder var core: Core

    private static var artSize: CGFloat { 24 }
    private static var artCorner: CGFloat { 6 }

    var body: some View {
        HStack(spacing: 8) {
            if playing {
                ArtworkThumb(image: artwork, size: Self.artSize, corner: Self.artCorner)
                    .transition(.scale.combined(with: .opacity))
            }
            core
            if playing {
                Waveform()
                    .transition(.opacity)
            }
        }
        .shadow(color: AppSettings.shared.hudGlow ? Island.accent.opacity(0.35) : .clear,
                radius: AppSettings.shared.hudGlow ? 6 : 0)
        .animation(Motion.reduceMotion ? nil : .easeOut(duration: 0.2), value: playing)
    }
}

/// Shared full-width level track for the volume/brightness pills: a faint capsule
/// background with a fill at `width × fraction`. The fill tints to `Island.accent`
/// when `hudTintAccent` is on, otherwise stays on the white primary hierarchy.
private struct LevelTrack: View {
    let fraction: CGFloat
    let width: CGFloat

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.14))
            Capsule().fill(AppSettings.shared.hudTintAccent ? Island.accent : Island.primary)
                .frame(width: width * min(1, max(0, fraction)))
                .animation(.easeOut(duration: 0.12), value: fraction)
        }
        .frame(width: width, height: 4)
    }
}

/// Charging / low-battery pill: plug in → green bolt + %, low battery → red warning.
struct ChargePill: View {
    let event: ChargeEvent

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(color)
            Text("\(event.percent)%")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(Island.primary)
        }
        .frame(height: 16)
        .accessibilityLabel(Text(event.low ? "Battery low, \(event.percent) percent"
                                 : event.charging ? "Charging, \(event.percent) percent"
                                 : "On battery, \(event.percent) percent"))
    }

    private var symbol: String {
        if event.low { return "battery.25percent" }
        return event.charging ? "battery.100percent.bolt" : "battery.75percent"
    }

    private var color: Color {
        if event.low { return Island.record }
        return event.charging ? Island.charge : Island.secondary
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
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .fill(.white.opacity(0.08))
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.4))
                        .foregroundStyle(Island.tertiary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

/// Compact-phase album art with a soft "lighting" glow: a blurred, low-opacity copy
/// of the same artwork blooms behind the rounded thumb so the art feels alive while
/// music plays (the boring.notch touch, reimplemented). The art gently scales up on
/// play. Both the bloom and the scale honor Reduce Motion — no pulsing, no growth.
struct CompactArtwork: View {
    let image: NSImage?
    let playing: Bool

    private static let size: CGFloat = 26
    private static let corner: CGFloat = 7

    var body: some View {
        ZStack {
            // Lighting bloom — only when there's real artwork AND music is playing.
            // A blurred, scaled, dimmed copy of the art reading as colored light
            // spilling out from behind the thumb. Reduce Motion keeps it static.
            if let image, playing {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: Self.size, height: Self.size)
                    .clipShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
                    .scaleEffect(1.35)
                    .blur(radius: 11)
                    .opacity(0.55)
                    .transition(.opacity)
            }

            ArtworkThumb(image: image, size: Self.size, corner: Self.corner)
                // A touch of bloom-shadow grounds the thumb even without artwork.
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                // Gentle scale-on-play (boring.notch's 0.85 idle / 1.0 playing), kept
                // subtle here. Reduce Motion holds it at full size — no growth.
                .scaleEffect(scale)
                .animation(Motion.reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.7),
                           value: playing)
        }
        .frame(width: Self.size, height: Self.size)
        .animation(Motion.reduceMotion ? nil : .easeInOut(duration: 0.45), value: playing)
    }

    private var scale: CGFloat {
        if Motion.reduceMotion { return 1 }
        return playing ? 1 : 0.9
    }
}

/// Four dancing bars while playing; settles to a calm low rest when paused. Tinted
/// from the Island white hierarchy so it reads as one family with the art and dots.
/// Runs at 30fps — the per-bar math is four sin() calls. Respects Reduce Motion
/// (static medium bars).
struct EQBars: View {
    var animating: Bool

    // Sizing/spacing constants so the visualizer reads as deliberate, not ad-hoc —
    // balanced against the 26pt art on the opposite shoulder.
    private static let barWidth: CGFloat = 2.5
    private static let barSpacing: CGFloat = 2.5
    private static let maxHeight: CGFloat = 15
    private static let restHeight: CGFloat = 3

    var body: some View {
        if Motion.reduceMotion {
            // Static, gently staggered bars — no pulsing for vestibular-sensitive users.
            bars { bar in 6 + CGFloat(bar % 2) * 4 }
        } else {
            // 30fps: the eased waveform reads as fluid at a quarter of the display-rate
            // redraw cost (this runs whenever music plays). Paused → bars hold at rest.
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animating)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                bars { bar in animating ? barHeight(t: t, bar: bar) : Self.restHeight }
            }
        }
    }

    private func bars(_ height: @escaping (Int) -> CGFloat) -> some View {
        HStack(alignment: .center, spacing: Self.barSpacing) {
            ForEach(0..<4, id: \.self) { bar in
                Capsule()
                    .fill(Island.primary)
                    .frame(width: Self.barWidth, height: height(bar))
            }
        }
        // Center-aligned so bars grow symmetrically from the midline (a level meter,
        // not a bottom-anchored sprout) — calmer and more balanced beside the art.
        .frame(height: Self.maxHeight, alignment: .center)
        .animation(animating ? nil : .easeOut(duration: 0.25), value: animating)
    }

    private func barHeight(t: Double, bar: Int) -> CGFloat {
        // Smooth positive waveform (no |sin| trough kink), per-bar frequency +
        // phase offsets so they never move in lockstep.
        let phase = t * (3.1 + Double(bar) * 1.1) + Double(bar) * 1.3
        let wave = 0.5 + 0.5 * sin(phase) * sin(phase * 0.37 + Double(bar))
        return Self.restHeight + (Self.maxHeight - Self.restHeight) * CGFloat(wave)
    }
}

/// One-line text that loops continuously at 30pt/s when it overflows (single
/// direction, 24pt gap, 2s lead hold — the native ticker pattern, not a ping-pong),
/// with faded edges; centers statically when it fits.
struct MarqueeText: View {
    let text: String
    @State private var textWidth: CGFloat = 0

    private static let speed: CGFloat = 30      // pt/s
    private static let gap: CGFloat = 24
    private static let lead: TimeInterval = 2.0 // hold before each loop

    var body: some View {
        GeometryReader { geo in
            let overflow = textWidth > geo.size.width
            if overflow, !Motion.reduceMotion {
                // 30fps == exactly 1pt per frame at 30pt/s — visually continuous.
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                    let cycle = Double(textWidth + Self.gap) / Double(Self.speed)
                    let t = ctx.date.timeIntervalSinceReferenceDate
                        .truncatingRemainder(dividingBy: cycle + Self.lead)
                    let progress = max(0, t - Self.lead) / cycle
                    let offset = -CGFloat(progress) * (textWidth + Self.gap)
                    HStack(spacing: Self.gap) {
                        marqueeLabel
                        marqueeLabel
                    }
                    .offset(x: offset)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                marqueeLabel
                    .frame(maxWidth: .infinity, alignment: .center)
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

    private var marqueeLabel: some View {
        // Smaller, lighter weight than the old 11/medium — a quiet caption under the
        // cutout, not the loudest thing in the compact. The art + EQ carry the energy.
        Text(text)
            .font(.system(size: 10.5, weight: .regular))
            .foregroundStyle(Island.secondary)
            .lineLimit(1)
            .fixedSize()
            .background(
                GeometryReader { tg in
                    Color.clear.onAppear { textWidth = tg.size.width }
                }
            )
    }
}
