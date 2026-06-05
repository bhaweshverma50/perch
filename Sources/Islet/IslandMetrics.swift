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
                  shelfCount: Int = 0, barItems: Int = 0) -> CGSize {
        switch phase {
        case .idle:
            return notch
        case .minimal:
            // Grows DOWN only — the under-notch line (focus glow) needs visible pixels;
            // sideways growth is compact territory. Synthetic pills are visible
            // already, so the glow renders inside them.
            guard !isSynthetic else { return notch }
            return CGSize(width: notch.width, height: notch.height + NotchGeometry.lip)
        case .compact:
            // Wings flanking the notch + room for one under-notch line. Staged for
            // the now-playing-wings task — nothing transitions here yet.
            return CGSize(width: 360, height: notch.height + 18)
        case .expanded:
            return expandedHull(for: tab, shelfCount: shelfCount, barItems: barItems)
        }
    }

    /// Content-hugging expanded hulls (rail 32 + gap 4 + body + bottom 12 included).
    private func expandedHull(for tab: IslandTab, shelfCount: Int, barItems: Int) -> CGSize {
        let clamped: (CGSize) -> CGSize = { s in
            CGSize(width: min(s.width, Self.maxHull.width),
                   height: min(s.height, Self.maxHull.height))
        }
        // Narrowest rail-bearing hull: dead zone (notch+24) + 2×outer pad + a
        // two-icon flank each side = 361 on the hardware notch — hence 364 floors.
        switch tab {
        case .media:
            return CGSize(width: 364, height: 124)
        case .shelf:
            guard shelfCount > 0 else { return CGSize(width: 364, height: 100) }
            // 76pt per tile cell + room for the drag hint; clamps to the max hull.
            let bodyW = 88 + CGFloat(shelfCount) * 76
            return clamped(CGSize(width: max(364, bodyW + 2 * Self.outerPadH), height: 132))
        case .clipboard:
            return CGSize(width: 388, height: 158)
        case .pomodoro:
            return CGSize(width: 364, height: 120)
        case .bar:
            // Two labelled chip rows + footer; width hugs the bigger row.
            let perRow = max(1, (barItems + 1) / 2)
            let bodyW = CGFloat(perRow) * 36 + 120
            return clamped(CGSize(width: max(420, bodyW), height: 178))
        }
    }
}
