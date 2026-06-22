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
    static let maxHull = CGSize(width: 628, height: 236)

    /// Spec: idle 10 / minimal 12 / compact 16 / expanded 20.
    static func bottomRadius(for phase: IslandPhase) -> CGFloat {
        switch phase {
        case .idle: return 10
        case .minimal: return 12
        case .compact: return 16
        case .expanded: return 20
        }
    }

    func hullSize(phase: IslandPhase, tab: IslandTab,
                  shelfCount: Int = 0, barItems: Int = 0,
                  mediaActive: Bool = true, todayCount: Int = 4,
                  clipsEmpty: Bool = false) -> CGSize {
        switch phase {
        case .idle:
            return notch
        case .minimal:
            // Grows DOWN only — the under-notch line (focus glow, privacy dots)
            // needs visible pixels; sideways growth is compact territory. Synthetic
            // pills are visible already, so the activity renders inside them.
            guard !isSynthetic else { return notch }
            return CGSize(width: notch.width, height: notch.height + NotchGeometry.lip)
        case .compact:
            // With media: wings flanking the notch + the under-notch line. Woken by
            // a transient pill alone (volume, charge): just enough for the pill —
            // an empty 360pt slab read as a glitch. The under-notch slot now hosts a
            // two-line volume/brightness pill, so the hull floors taller (~58) than the
            // old single-line layout to keep the full-width bar from clipping.
            let height = max(notch.height + 26, 58)
            let width = mediaActive ? max(360, notch.width + 120) : notch.width + 24
            return CGSize(width: width, height: height)
        case .expanded:
            return expandedHull(for: tab, shelfCount: shelfCount, barItems: barItems,
                                todayCount: todayCount, clipsEmpty: clipsEmpty)
        }
    }

    /// Narrowest hull that fits the rail: dead zone (notch + 24) + 2×outer pad +
    /// a three-icon flank (3×28 + 2×6 gaps) each side = 429 on the hardware notch.
    static let railFloor: CGFloat = 430

    /// Content-hugging expanded hulls (rail 32 + gap 4 + body + bottom 12 included).
    /// Every module is floored to `railFloor` — the rail renders on all of them.
    /// Empty states hug too: a near-empty module must not open as an oversized slab.
    private func expandedHull(for tab: IslandTab, shelfCount: Int, barItems: Int,
                              todayCount: Int, clipsEmpty: Bool) -> CGSize {
        let clamped: (CGSize) -> CGSize = { s in
            CGSize(width: min(max(s.width, Self.railFloor), Self.maxHull.width),
                   height: min(s.height, Self.maxHull.height))
        }
        switch tab {
        case .media:
            return clamped(CGSize(width: 430, height: 124))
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
