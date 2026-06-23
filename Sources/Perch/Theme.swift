import AppKit
import SwiftUI

/// One motion family for the whole island (design §5, boring.notch-calibrated).
/// The single most-hated behavior in this app category is overshoot on CLOSE —
/// open gets a touch of bounce, close is critically damped, always.
enum Motion {
    /// idle/minimal/compact → expanded: slight bounce announces the surface.
    static let open = Animation.spring(response: 0.42, dampingFraction: 0.80)
    /// expanded → resting: settles flush against the bezel, zero overshoot.
    static let close = Animation.spring(response: 0.45, dampingFraction: 1.0)
    /// Resting-surface swaps (idle↔minimal↔compact): small, quick, calm.
    static let resting = Animation.spring(response: 0.34, dampingFraction: 0.85)
    /// Module-to-module hull morph while expanded (drawer feel).
    static let morph = Animation.spring(response: 0.36, dampingFraction: 0.84)
    /// Transient under-notch pills (HUD, charge).
    static let pillIn = Animation.spring(response: 0.28, dampingFraction: 0.78)
    static let pillOut = Animation.spring(response: 0.30, dampingFraction: 0.90)

    /// Content choreography: the hull leads, content follows.
    static let contentIn = Animation.easeOut(duration: 0.16).delay(0.10)
    static let contentOut = Animation.easeOut(duration: 0.10)
    static let tabIn = Animation.easeOut(duration: 0.14).delay(0.08)
    static let tabOut = Animation.easeOut(duration: 0.12)

    /// The close spring's settling time — the panel may only shrink after this.
    static let closeSettle: TimeInterval = 0.60

    /// Spring for a phase transition. `reduceMotion` degrades to a quick fade-rate
    /// ease so the island still works for vestibular-sensitive users.
    static func phase(from old: IslandPhase, to new: IslandPhase) -> Animation {
        guard !reduceMotion else { return reduced }
        if new == .expanded { return open }
        if old == .expanded { return close }
        return resting
    }

    /// The same fade-rate ease `phase` falls back to. Tab morphs and resting-hull
    /// republishes route through this too, so Reduce Motion degrades EVERY hull
    /// transaction to a cross-fade (spec §5), not just phase changes.
    static let reduced = Animation.easeOut(duration: 0.18)

    /// Hull morph for a module-to-module tab switch — degrades under Reduce Motion.
    static var tabMorph: Animation { reduceMotion ? reduced : morph }

    /// Resting-hull republish (in-phase growth, resting surface swaps) — degrades too.
    static var restingMorph: Animation { reduceMotion ? reduced : resting }

    static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

/// Alignment tick on snap interactions (expand, collapse, module snap). Trackpads
/// without Force Touch simply ignore it.
enum Haptics {
    @MainActor
    static func snap() {
        guard AppSettings.shared.hapticsEnabled else { return }
        NSHapticFeedbackManager.defaultPerformer
            .perform(.alignment, performanceTime: .drawCompleted)
    }
}

/// Type + color tokens (design §8). Every module draws from this scale — no ad-hoc
/// sizes or opacities.
enum Island {
    // Type scale.
    static func title(_ weight: Font.Weight = .semibold) -> Font { .system(size: 13, weight: weight) }
    static let body = Font.system(size: 12)
    static let caption = Font.system(size: 11)
    static let micro = Font.system(size: 9, weight: .semibold)

    // White hierarchy.
    static let primary = Color.white.opacity(0.95)
    static let secondary = Color.white.opacity(0.62)
    static let tertiary = Color.white.opacity(0.40)
    static let surface = Color.white.opacity(0.07)
    static let surfaceHover = Color.white.opacity(0.13)
    static let hairline = Color.white.opacity(0.08)

    // Accents.
    static let focus = Color(red: 1.0, green: 0.54, blue: 0.12)        // #FF8A1E
    static let record = Color(red: 1.0, green: 0.23, blue: 0.19)       // #FF3B30
    static let camera = Color(red: 0.20, green: 0.84, blue: 0.29)      // privacy green
    static let charge = Color(red: 0.20, green: 0.84, blue: 0.29)
}

// MARK: - Shared interaction polish

/// Hover-brightens + press-shrinks any island control — the rollover feedback every
/// native macOS control has and `.buttonStyle(.plain)` lacks.
struct IslandChipStyle: ButtonStyle {
    var shape: AnyShape = AnyShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    var baseOpacity: Double = 1
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(hovering ? Island.surfaceHover : Island.surface, in: shape)
            .contentShape(shape)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : baseOpacity)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

/// Bare hover/press feedback for icon buttons that draw their own background.
struct IslandIconStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : (hovering ? 1.08 : 1))
            .brightness(hovering ? 0.15 : 0)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

/// Unified empty state: one glyph size, one text style, one layout for every module.
struct EmptyHint: View {
    let symbol: String
    let text: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 20))
                .foregroundStyle(Island.tertiary)
            Text(text)
                .font(Island.caption)
                .foregroundStyle(Island.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
