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
    /// Real audio for the EQ bars. Held directly (nested `@Published`s don't propagate
    /// through `state`) so the visualizer refreshes on live levels; falls back to the
    /// sim while `hasLiveAudio` is false.
    @ObservedObject var audio: AudioLevelMonitor
    let notchWidth: CGFloat
    var mediaPresent: Bool
    /// True during the brief post-track-change window: the title flashes in the under-
    /// notch slot, then it settles back to art + EQ only.
    var sneaking: Bool
    var artworkNS: Namespace.ID

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                // Left wing — artwork tight against the notch's left shoulder. No extras:
                // the compact is just art + EQ flanking the cutout.
                if mediaPresent {
                    CompactArtwork(image: media.artwork, playing: media.isPlaying)
                        .matchedGeometryEffect(id: "media.art", in: artworkNS)
                        .padding(.trailing, 6)
                }
                Color.clear.frame(width: notchWidth, height: 1)   // ← hardware notch
                // Right wing — EQ tight against the notch's right shoulder.
                if mediaPresent {
                    EQBars(animating: media.isPlaying, audio: audio)
                        .padding(.leading, 6)
                }
            }
            .frame(height: 30)
            // Outer margin so the wings clear the hull's rounded corners (≥ the compact
            // bottom radius) — without it the art/EQ get chopped at the sides. The wings
            // STAY visible under a pill now (volume/brightness ride the sneak layout:
            // art + EQ flanking, bar in the slot below in place of the title).
            .padding(.horizontal, 18)

            // Under-notch slot — rendered ONLY when something lives there: a transient
            // pill, or a sneak-peek title after a track change. Steady music collapses
            // to art + EQ (the hull shortens to match, via compactSlot).
            if transientPill != nil || sneaking {
                ZStack {
                    if mediaPresent, sneaking, transientPill == nil {
                        MarqueeText(text: marqueeText)
                            .padding(.horizontal, 26)
                            .id(marqueeText)   // recreate per track → scroll restarts cleanly
                    }
                    if let pill = transientPill {
                        pill.transition(pillTransition)
                    }
                }
                .frame(height: 22)
                .animation(Motion.pillOut, value: hud.event)
                .animation(Motion.pillOut, value: brightness.event)
                .animation(Motion.pillOut, value: power.event)
            }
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
            return AnyView(BrightnessPill(level: level))
        }
        if let event = hud.event {
            return AnyView(HUDPill(event: event, device: hud.device))
        }
        if let event = power.event { return AnyView(ChargePill(event: event)) }
        return nil
    }

    private var marqueeText: String {
        media.trackArtist.isEmpty ? media.trackTitle : "\(media.trackTitle) — \(media.trackArtist)"
    }
}

/// Volume pill: ONE clean line — speaker glyph + output-device-type icon + full-width
/// level track + %. Structurally identical to the brightness pill so the two read as
/// one family (the old two-line "device name on top" layout looked broken in the wide
/// hull — long name shoved the % to the edge and left the bar stranded short-left).
/// Centered under the notch for 1.6s per change.
struct HUDPill: View {
    let event: HUDEvent
    var device: HUDDevice?

    var body: some View {
        HUDPillShell {
            HStack(spacing: 10) {
                Image(systemName: speakerSymbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Island.primary)
                LevelTrack(fraction: event.muted ? 0 : CGFloat(event.level))
            }
            // Match the now-playing row's outer padding so the glyph sits under the
            // album art and the bar fills out to under the EQ — one aligned column.
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 18)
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

/// Brightness pill: structurally identical to the volume pill — glyph + a full-width
/// level track that fills the slot — so the two read as one family under the notch.
struct BrightnessPill: View {
    let level: Float

    var body: some View {
        HUDPillShell {
            HStack(spacing: 10) {
                Image(systemName: level < 0.34 ? "sun.min" : "sun.max")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Island.primary)
                LevelTrack(fraction: CGFloat(level))
            }
            // Same aligned column as the volume pill / now-playing row.
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 18)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Brightness \(Int(level * 100)) percent"))
    }
}

/// Renders a HUD pill's core (glyph + bar + %) with an optional accent glow. The
/// now-playing album art + EQ already sit in the compact top row, so the pill itself
/// adds NO second art or waveform — stacking those under the notch read as two
/// overlapping music UIs. Honors `hudGlow` with a soft accent shadow.
private struct HUDPillShell<Core: View>: View {
    @ViewBuilder var core: Core

    var body: some View {
        core
            .shadow(color: AppSettings.shared.hudGlow ? Island.accent.opacity(0.35) : .clear,
                    radius: AppSettings.shared.hudGlow ? 6 : 0)
    }
}

/// Shared level track for the volume/brightness pills: a faint capsule background with
/// a fill at `fraction` of whatever width it's given — it FILLS the space (GeometryReader)
/// so the bar spans the full slot. Tints to `Island.accent` when `hudTintAccent` is on.
private struct LevelTrack: View {
    let fraction: CGFloat

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.14))
                Capsule().fill(AppSettings.shared.hudTintAccent ? Island.accent : Island.primary)
                    .frame(width: geo.size.width * min(1, max(0, fraction)))
                    .animation(.easeOut(duration: 0.12), value: fraction)
            }
        }
        .frame(height: 4)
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

    private static let size: CGFloat = 22
    private static let corner: CGFloat = 6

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
                    // Keep the bloom tight — a wide one bleeds below the bezel and makes
                    // the compact read taller than it is.
                    .scaleEffect(1.18)
                    .blur(radius: 6)
                    .opacity(0.4)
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
    /// Real audio. When `hasLiveAudio`, the four bars track FFT bands; otherwise the
    /// existing sim drives them. Held directly so the live path refreshes (nested
    /// `@Published`s don't propagate through `state`).
    @ObservedObject var audio: AudioLevelMonitor

    // Sizing/spacing constants so the visualizer reads as deliberate, not ad-hoc —
    // balanced against the 26pt art on the opposite shoulder.
    private static let barWidth: CGFloat = 2.5
    private static let barSpacing: CGFloat = 2.5
    private static let maxHeight: CGFloat = 15
    private static let restHeight: CGFloat = 3

    /// Four bars span the 8 log-spaced bands — lower-mid, mid, upper-mid, high — so
    /// the visualizer leans on the musically busy middle rather than the sub-bass /
    /// air extremes (which barely move on most output).
    private static let bandIndices = [1, 3, 4, 6]

    var body: some View {
        if Motion.reduceMotion {
            // Static, gently staggered bars — no pulsing for vestibular-sensitive users
            // (no reaction to real audio under Reduce Motion either).
            bars { bar in 6 + CGFloat(bar % 2) * 4 }
        } else if animating, audio.hasLiveAudio {
            // Live path: heights come from the FFT bands (AGC-smoothed in the monitor).
            // Observing `audio` drives the refresh; a short easeOut bridges the discrete
            // buffer publishes so the bars glide instead of twitching.
            bars { bar in liveHeight(bar: bar) }
                .animation(.easeOut(duration: 0.09), value: audio.bands)
        } else {
            // Sim path — unchanged. 30fps: the eased waveform reads as fluid at a quarter
            // of the display-rate redraw cost. Paused → bars hold at rest.
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animating)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                bars { bar in animating ? barHeight(t: t, bar: bar) : Self.restHeight }
            }
        }
    }

    /// Map one of the four bars onto its band magnitude (0…1), scaled into the same
    /// restHeight…maxHeight range the sim uses so the live and sim looks match.
    private func liveHeight(bar: Int) -> CGFloat {
        let idx = Self.bandIndices[bar]
        let mag = idx < audio.bands.count ? CGFloat(audio.bands[idx]) : 0
        return Self.restHeight + (Self.maxHeight - Self.restHeight) * min(1, max(0, mag))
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
