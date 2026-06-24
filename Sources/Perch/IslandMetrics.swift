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
    /// dashboard (media + calendar + mirror side-by-side). Still far inside the
    /// pre-grown panel's screen footprint (720 + 2×40 gutter = 800 ≪ a notched
    /// Mac's ≥1512pt width), so the transparent margin never runs off-screen.
    static let maxHull = CGSize(width: 720, height: 236)

    /// The idle face's visible "chin": a rounded black lip hanging BELOW the hardware
    /// notch, full notch width so it reads as the notch's own lower edge (not a tab).
    /// The notch itself is bezel-occluded — anything drawn inside it is invisible — so
    /// the eyes live in this lip. `idleFaceLip` is its visible height below the notch.
    static let idleFaceLip: CGFloat = 20

    // MARK: - "Home" dashboard (media tab, expanded)
    //
    // When the media tab is expanded it can compose adjacent modules into a
    // horizontal dashboard: media (always) + an optional calendar column +
    // an optional mirror column, hairline-divided. These body-level widths are
    // the SINGLE source of truth shared by the sizing path (expandedHull) and the
    // render path (ExpandedIsland) — they MUST agree or content clips / the hull
    // grows dead space. Body-level == inside the 2×outerPadH the host applies.

    /// Media column body width when it shares the hull with at least one side
    /// column. (Solo media keeps its roomier 402pt body — see `.media` below.)
    static let dashMediaWidth: CGFloat = 300
    /// Compact calendar column: a date header + a couple of event rows.
    static let dashCalendarWidth: CGFloat = 188
    /// Compact mirror tile (~16:10 in the ~150pt expanded body height).
    static let dashMirrorWidth: CGFloat = 150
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
    static func mediaDashboard(screenWidth: CGFloat, wantCalendar: Bool, wantMirror: Bool)
        -> (width: CGFloat, calendar: Bool, mirror: Bool) {
        // Solo media is unchanged: the original 430pt hull / 402pt body.
        guard wantCalendar || wantMirror else { return (430, false, false) }

        // The widest the hull may ever be: the pre-grown panel ceiling, and never
        // wider than the screen can host (leave a margin so the rounded hull + its
        // shadow don't kiss the screen edges).
        let ceiling = min(maxHull.width, screenWidth - 48)

        // bodyWidth(...) → the full hull width for a given column set.
        func hull(calendar: Bool, mirror: Bool) -> CGFloat {
            var body = dashMediaWidth
            if calendar { body += dashSeparator + dashCalendarWidth }
            if mirror { body += dashSeparator + dashMirrorWidth }
            return body + 2 * outerPadH
        }

        var calendar = wantCalendar
        var mirror = wantMirror
        // Trim the cheapest-to-lose column first if we can't fit both: mirror is a
        // nicety, calendar carries information, so mirror drops before calendar.
        if hull(calendar: calendar, mirror: mirror) > ceiling { mirror = false }
        if hull(calendar: calendar, mirror: mirror) > ceiling { calendar = false }
        return (hull(calendar: calendar, mirror: mirror), calendar, mirror)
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
                  dashCalendar: Bool = false, dashMirror: Bool = false,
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
                                dashCalendar: dashCalendar, dashMirror: dashMirror,
                                screenWidth: screenWidth)
        }
    }

    /// Narrowest hull that fits the rail: dead zone (notch + 24) + 2×outer pad +
    /// a three-icon flank (3×28 + 2×6 gaps) each side = 429 on the hardware notch.
    static let railFloor: CGFloat = 430

    /// Content-hugging expanded hulls (rail 32 + gap 4 + body + bottom 12 included).
    /// Every module is floored to `railFloor` — the rail renders on all of them.
    /// Empty states hug too: a near-empty module must not open as an oversized slab.
    private func expandedHull(for tab: IslandTab, shelfCount: Int, barItems: Int,
                              todayCount: Int, clipsEmpty: Bool,
                              dashCalendar: Bool = false, dashMirror: Bool = false,
                              screenWidth: CGFloat = .greatestFiniteMagnitude) -> CGSize {
        let clamped: (CGSize) -> CGSize = { s in
            CGSize(width: min(max(s.width, Self.railFloor), Self.maxHull.width),
                   height: min(s.height, Self.maxHull.height))
        }
        switch tab {
        case .media:
            // Solo media hugs to 430×124; with a calendar and/or mirror column it
            // grows to the dashboard width (mediaDashboard is the shared truth).
            let dash = Self.mediaDashboard(screenWidth: screenWidth,
                                           wantCalendar: dashCalendar, wantMirror: dashMirror)
            // A side column needs the taller body (a couple of event rows / the
            // mirror tile); solo media keeps its compact 124.
            let height: CGFloat = (dash.calendar || dash.mirror) ? 168 : 124
            return clamped(CGSize(width: dash.width, height: height))
        case .shelf:
            guard shelfCount > 0 else { return clamped(CGSize(width: 430, height: 100)) }
            // 76pt per tile cell + room for the AirDrop pad; clamps to the max hull.
            let bodyW = 88 + CGFloat(shelfCount) * 76
            return clamped(CGSize(width: bodyW + 2 * Self.outerPadH + 62, height: 132))
        case .clipboard:
            // The list was too short (~2 rows). Grow the populated hull to the max so
            // ~190pt of scrollable list shows (chrome ≈ rail 32 + gap 4 + search ≈ 32 +
            // bottom 12). Scoped to this tab — other modules keep their own heights.
            return clamped(CGSize(width: 430, height: clipsEmpty ? 100 : 236))
        case .today:
            // Focus row (28) + divider + event rows (~26 each) + chrome. Hugs the
            // actual rows instead of always blocking out four.
            let rows = max(1, min(todayCount, 4))
            return clamped(CGSize(width: 430, height: 104 + CGFloat(rows) * 20))
        case .shortcuts:
            return clamped(CGSize(width: 430, height: 132))
        case .cam:
            return clamped(CGSize(width: 430, height: 236))
        case .bar:
            // Two labelled chip rows + footer; width hugs the bigger row.
            let perRow = max(1, (barItems + 1) / 2)
            let bodyW = CGFloat(perRow) * 36 + 120
            return clamped(CGSize(width: bodyW, height: 178))
        }
    }
}
