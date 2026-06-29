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

    /// Expanded layer: hold until the `open` spring has covered most of its distance,
    /// then fade as it settles (in); fade across the collapse so the shell never shrinks
    /// empty (out). This stays clean ONLY because phase changes are debounced to the
    /// settle window (`IslandState`) — a transition is never interrupted mid-fade, so
    /// this timed fade can't drift out of sync with the hull. `reduceMotion` strips it.
    static var expandIn: Animation { reduceMotion ? reduced : .easeOut(duration: 0.20).delay(0.22) }
    static var expandOut: Animation { reduceMotion ? reduced : .easeOut(duration: 0.26) }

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
    static let focus = Color(red: 1.0, green: 0.54, blue: 0.12)        // #FF8A1E — the brand constant
    static let record = Color(red: 1.0, green: 0.23, blue: 0.19)       // #FF3B30
    static let camera = Color(red: 0.20, green: 0.84, blue: 0.29)      // privacy green
    static let charge = Color(red: 0.20, green: 0.84, blue: 0.29)
}

// MARK: - Accent resolution

extension Color {
    /// Parse "#RRGGBB" or "RRGGBB" into 0...1 RGB components. nil if malformed.
    static func rgbComponents(hex: String) -> (r: Double, g: Double, b: Double)? {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        return (Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }

    /// nil if the hex is malformed.
    static func hexOrNil(_ hex: String) -> Color? {
        guard let c = rgbComponents(hex: hex) else { return nil }
        return Color(red: c.r, green: c.g, blue: c.b)
    }
}

extension Island {
    /// The live accent from settings: system blue, Perch orange, or the user's custom hex.
    /// New UI reads this; the ~50 existing `Island.focus` call sites stay on the brand constant.
    @MainActor static var accent: Color {
        switch AppSettings.shared.accentChoice {
        case .system: return Color(nsColor: .controlAccentColor)
        case .perch:  return focus
        case .custom: return Color.hexOrNil(AppSettings.shared.accentCustomHex) ?? focus
        }
    }

    /// Text/glyph colour that READS on top of `accent`. The brand orange is bright —
    /// white on it is weak — so a light accent gets near-black; a dark one keeps white.
    /// Picked by perceived luminance so it's correct for any custom/system accent too.
    @MainActor static var onAccent: Color {
        let c: (r: Double, g: Double, b: Double)
        switch AppSettings.shared.accentChoice {
        case .perch:  c = (1.0, 0.54, 0.12)
        case .custom: c = Color.rgbComponents(hex: AppSettings.shared.accentCustomHex) ?? (1.0, 0.54, 0.12)
        case .system:
            let ns = NSColor.controlAccentColor.usingColorSpace(.sRGB)
            c = (Double(ns?.redComponent ?? 0.4), Double(ns?.greenComponent ?? 0.5), Double(ns?.blueComponent ?? 1.0))
        }
        let luminance = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
        return luminance > 0.6 ? Color.black.opacity(0.85) : .white
    }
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
