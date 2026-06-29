import CoreGraphics

/// The island's four presentation states, Dynamic-Island style (HIG Live Activities):
/// idle (invisible, hugs the notch), minimal (one background activity peeking out),
/// compact (glanceable live activity — wings + marquee), expanded (interactive).
enum IslandPhase: Equatable {
    case idle, minimal, compact, expanded
}

/// Pure sizing for every island state — content-hugging, no fixed panel. All hulls are
/// top-anchored and centered on the notch; the caller turns them into window rects via
/// `NotchGeometry.panelRect(forHull:)`.
struct IslandMetrics {
    /// Hardware notch (or synthetic pill) size — the idle hull.
    let notch: CGSize
    /// Synthetic pills are fully visible, so minimal-state activity renders INSIDE
    /// the pill — no glow lip below it.
    var isSynthetic: Bool = false

    // Chrome shared by every expanded module: icon rail on the notch row, a small gap,
    // then the body, then bottom padding.
    static let railHeight: CGFloat = 32
    static let bodyGap: CGFloat = 4
    static let outerPadH: CGFloat = 14
    static let outerPadBottom: CGFloat = 12

    /// The panel pre-grows ONCE to this on expansion; module-to-module morphs then
    /// animate the black shape inside a static window (zero panel resizes → the
    /// spurious-mouseExited storm can't fire while the pointer is inside).
    /// Width has headroom for the widest reachable hull — the media tab's "Home"
    /// dashboard (media + calendar + mirror side-by-side), sized so all three fit
    /// COMFORTABLY. Still well inside the pre-grown panel's footprint (880 + 2×40
    /// gutter = 960 ≪ a notched Mac's ≥1512pt width), so the margin never clips.
    static let maxHull = CGSize(width: 1060, height: 236)

    /// The idle face's visible "chin": a rounded black lip hanging BELOW the hardware
    /// notch, full notch width so it reads as the notch's own lower edge (not a tab).
    /// The notch itself is bezel-occluded — anything drawn inside it is invisible — so
    /// the eyes live in this lip. `idleFaceLip` is its visible height below the notch.
    static let idleFaceLip: CGFloat = 28

    // MARK: - "Home" dashboard (media tab, expanded)
    //
    // When the media tab is expanded it can compose adjacent modules into a
    // horizontal dashboard: media (always) + an optional calendar column +
    // an optional mirror column, hairline-divided. These body-level widths are
    // the SINGLE source of truth shared by the sizing path (expandedHull) and the
    // render path (ExpandedIsland) — they MUST agree or content clips / the hull
    // grows dead space. Body-level == inside the 2×outerPadH the host applies.

    /// Media column body width when it shares the hull with at least one side
    /// column — roomy enough for the full bottom transport (5 controls) + text.
    static let dashMediaWidth: CGFloat = 400
    /// Compact calendar column: a date header + a couple of event rows.
    static let dashCalendarWidth: CGFloat = 210
    /// Mirror tile, sized to sit comfortably beside the media + calendar.
    static let dashMirrorWidth: CGFloat = 176
    /// Weather column: condition glyph + big temperature + hi/lo.
    static let dashWeatherWidth: CGFloat = 168
    /// One vertical hairline separator's footprint in the columns' HStack:
    /// spacing on each side (dashColumnGap) + the 1pt rule.
    static let dashColumnGap: CGFloat = 12
    private static var dashSeparator: CGFloat { 2 * dashColumnGap + 1 }

    /// Which side columns the media-tab dashboard shows, and the TOTAL hull width
    /// that exactly fits them — pure so both the hull math and the view compose
    /// against one answer. Columns are added greedily (calendar, then mirror) only
    /// while the resulting hull stays within both the max hull AND the screen (drop
    /// side columns gracefully on a too-narrow display rather than overflow).
    /// `wantCalendar`/`wantMirror` are the feature gates resolved by the caller
    /// (today-enabled + has events; mirrorEnabled).
    static func mediaDashboard(screenWidth: CGFloat, wantCalendar: Bool,
                               wantWeather: Bool = false, wantMirror: Bool)
        -> (width: CGFloat, calendar: Bool, weather: Bool, mirror: Bool) {
        // Solo media: a comfortable card for the big cover + text + bottom transport.
        guard wantCalendar || wantWeather || wantMirror else { return (460, false, false, false) }

        // The widest the hull may ever be: the pre-grown panel ceiling, and never
        // wider than the screen can host (leave a margin so the rounded hull + its
        // shadow don't kiss the screen edges).
        let ceiling = min(maxHull.width, screenWidth - 48)

        // hull(...) → the full hull width for a given column set.
        func hull(_ calendar: Bool, _ weather: Bool, _ mirror: Bool) -> CGFloat {
            var body = dashMediaWidth
            if calendar { body += dashSeparator + dashCalendarWidth }
            if weather { body += dashSeparator + dashWeatherWidth }
            if mirror { body += dashSeparator + dashMirrorWidth }
            return body + 2 * outerPadH
        }

        var calendar = wantCalendar, weather = wantWeather, mirror = wantMirror
        // Trim cheapest-to-lose first when we can't fit them all: mirror (a nicety),
        // then weather, then calendar (carries the most information).
        if hull(calendar, weather, mirror) > ceiling { mirror = false }
        if hull(calendar, weather, mirror) > ceiling { weather = false }
        if hull(calendar, weather, mirror) > ceiling { calendar = false }
        return (hull(calendar, weather, mirror), calendar, weather, mirror)
    }

    /// Spec: idle 10 / minimal 12 / compact 16 / expanded 20.
    static func bottomRadius(for phase: IslandPhase) -> CGFloat {
        switch phase {
        case .idle: return 10
        case .minimal: return 12
        case .compact: return 16
        case .expanded: return 20
        }
    }

    /// `dashCalendar`/`dashMirror` are the media-tab "Home" dashboard gates; default
    /// OFF so every existing caller (and the solo media hull) is byte-for-byte
    /// unchanged. `screenWidth` bounds the dashboard so it drops side columns on a
    /// narrow display instead of overflowing.
    func hullSize(phase: IslandPhase, tab: IslandTab,
                  shelfCount: Int = 0, barItems: Int = 0,
                  mediaActive: Bool = true, todayCount: Int = 4,
                  clipsEmpty: Bool = false,
                  dashCalendar: Bool = false, dashWeather: Bool = false, dashMirror: Bool = false,
                  idleFace: Bool = false, compactSlot: Bool = true,
                  screenWidth: CGFloat = .greatestFiniteMagnitude) -> CGSize {
        switch phase {
        case .idle:
            // Real notch: idle hugs the bezel and is invisible — UNLESS the idle
            // face is on, which needs a small visible chin below the notch to live
            // in. Synthetic pills are already visible, so the face renders inside
            // them and no chin is added.
            guard idleFace, !isSynthetic else { return notch }
            return CGSize(width: notch.width, height: notch.height + Self.idleFaceLip)
        case .minimal:
            // Grows DOWN only — the under-notch line (focus glow, privacy dots)
            // needs visible pixels; sideways growth is compact territory. Synthetic
            // pills are visible already, so the activity renders inside them.
            guard !isSynthetic else { return notch }
            return CGSize(width: notch.width, height: notch.height + NotchGeometry.lip)
        case .compact:
            // With media: wings flanking the notch + (only when needed) the under-notch
            // line. The slot is reserved ONLY for a transient pill or a sneak-peek title
            // (`compactSlot`); steady music is art + EQ, so the hull stays short. Woken
            // by a pill alone: wide enough for the single-line pill so it never clips.
            // Steady music hugs the notch: art + EQ flank the cutout, just a hair of
            // chin below it. The under-notch slot (sneak title / pill) is a MINIMAL
            // extra height that drops away again — never a tall slab.
            // Steady = top row only, hugging the notch. Slot active = top row + a
            // minimal under-notch line (title / bar); floor 54 fits that content (30 +
            // 22 + 1) without empty space, so the extension stays small.
            // Steady wings recess a touch ABOVE the notch's bottom so the compact reads
            // shorter than the cutout (floored to the art row so it never clips).
            let height = compactSlot ? max(notch.height + 16, 54) : max(notch.height - 4, 32)
            // Width gives the wings margin from the rounded corners so the art + EQ
            // aren't clipped, while staying short of the old 360 slab. Also wide enough
            // for the single-line pill (~225pt) when one wakes it.
            let width = mediaActive ? max(notch.width + 96, 248) : max(notch.width + 24, 248)
            return CGSize(width: width, height: height)
        case .expanded:
            return expandedHull(for: tab, shelfCount: shelfCount, barItems: barItems,
                                todayCount: todayCount, clipsEmpty: clipsEmpty,
                                dashCalendar: dashCalendar, dashWeather: dashWeather,
                                dashMirror: dashMirror, screenWidth: screenWidth)
        }
    }

    /// Narrowest hull that fits the rail: dead zone (notch + 24) + 2×outer pad +
    /// a three-icon flank (3×28 + 2×6 gaps) each side = 429 on the hardware notch.
    static let railFloor: CGFloat = 430

    /// One height shared by every expanded tab so switching modules never resizes the
    /// island vertically — the now-playing card, drop zones, clipboard grid, calendar,
    /// etc. all live in the same container and scroll/hug within it.
    static let expandedHeight: CGFloat = 228

    /// Content-hugging expanded hulls (rail 32 + gap 4 + body + bottom 12 included).
    /// Every module is floored to `railFloor` — the rail renders on all of them.
    /// Empty states hug too: a near-empty module must not open as an oversized slab.
    private func expandedHull(for tab: IslandTab, shelfCount: Int, barItems: Int,
                              todayCount: Int, clipsEmpty: Bool,
                              dashCalendar: Bool = false, dashWeather: Bool = false,
                              dashMirror: Bool = false,
                              screenWidth: CGFloat = .greatestFiniteMagnitude) -> CGSize {
        let clamped: (CGSize) -> CGSize = { s in
            CGSize(width: min(max(s.width, Self.railFloor), Self.maxHull.width),
                   height: min(s.height, Self.maxHull.height))
        }
        // Every tab shares ONE expanded SIZE — the home (media) width AND a single
        // height — so switching tabs never jumps the island (sideways or taller). Each
        // module scrolls/hugs within that consistent container.
        let dash = Self.mediaDashboard(screenWidth: screenWidth, wantCalendar: dashCalendar,
                                       wantWeather: dashWeather, wantMirror: dashMirror)
        return clamped(CGSize(width: dash.width, height: Self.expandedHeight))
    }
}
