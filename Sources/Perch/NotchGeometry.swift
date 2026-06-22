import AppKit

/// Pure geometry for the island window. Separated from AppKit lookups so the math is
/// unit-testable: pass in the screen frame + notch metrics, get window rects back.
struct NotchGeometry: Equatable {
    /// Full screen frame in global (bottom-left-origin) coordinates.
    let screen: CGRect
    /// Width of the hardware notch (or the synthetic stand-in on notchless displays).
    let notchWidth: CGFloat
    /// Height of the notch / menu-bar strip the collapsed island hugs.
    let notchHeight: CGFloat
    /// True when there is no hardware notch and we render a visible pill instead.
    let isSynthetic: Bool

    /// How far the glow shape peeks below the hardware notch. The physical notch
    /// occludes everything inside its own bounds, so without this lip the collapsed
    /// pomodoro glow would never be visible. Only used while something needs to show.
    static let lip: CGFloat = 6

    /// Collapsed window rect: hugs the hardware notch EXACTLY — fully occluded by the
    /// bezel, so idle Perch is invisible and never paints over windows below the bar.
    var collapsedRect: CGRect {
        CGRect(x: screen.midX - notchWidth / 2,
               y: screen.maxY - notchHeight,
               width: notchWidth,
               height: notchHeight)
    }

    /// Collapsed rect plus the visible lip below the notch — swapped in only while the
    /// collapsed state has something to show (pomodoro glow). Synthetic pills are fully
    /// visible already, so they never need the lip.
    var glowRect: CGRect {
        guard !isSynthetic else { return collapsedRect }
        var r = collapsedRect
        r.origin.y -= Self.lip
        r.size.height += Self.lip
        return r
    }

    /// Width of the top-center strip of the EXPANDED island that the hardware notch
    /// physically occludes (plus breathing room). Expanded layouts must keep content
    /// out of it — screenshots show those pixels, eyes don't.
    var contentDeadZoneWidth: CGFloat { isSynthetic ? 0 : notchWidth + 24 }

    /// Window rect for any island hull: top-anchored, centered on the notch.
    func panelRect(forHull size: CGSize) -> CGRect {
        CGRect(x: screen.midX - size.width / 2,
               y: screen.maxY - size.height,
               width: size.width,
               height: size.height)
    }

    /// Side/bottom gutter on the pre-grown panel so spring overshoot and the
    /// expanded shadow have pixels to draw into (they were clipped flat at the
    /// window edge). The gutter stays click-through via the hull hit test.
    static let panelGutter: CGFloat = 40

    /// The pre-grow rect: the panel jumps here ONCE when the island expands, so
    /// module-to-module morphs never resize the window (see IslandMetrics.maxHull).
    var maxPanelRect: CGRect {
        var r = panelRect(forHull: IslandMetrics.maxHull)
        r.origin.x -= Self.panelGutter
        r.origin.y -= Self.panelGutter
        r.size.width += 2 * Self.panelGutter
        r.size.height += Self.panelGutter
        return r
    }

    var metrics: IslandMetrics {
        IslandMetrics(notch: CGSize(width: notchWidth, height: notchHeight),
                      isSynthetic: isSynthetic)
    }

    /// Build from a screen, detecting hardware notch metrics; falls back to a synthetic
    /// pill on displays without one (so the POC runs anywhere, external monitors incl.).
    static func detect(for screen: NSScreen) -> NotchGeometry {
        let frame = screen.frame
        let topInset = screen.safeAreaInsets.top
        if topInset > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            // Hardware notch: the gap between the two auxiliary menu-bar areas.
            let width = frame.width - left.width - right.width
            return NotchGeometry(screen: frame, notchWidth: max(width, 120),
                                 notchHeight: topInset, isSynthetic: false)
        }
        // Synthetic notch: menu-bar-height pill, fixed comfortable width.
        let menuBar = NSStatusBar.system.thickness   // 24pt on standard displays
        return NotchGeometry(screen: frame, notchWidth: 220,
                             notchHeight: menuBar, isSynthetic: true)
    }

    /// Prefer the built-in (notched) display; fall back to the main screen.
    static func preferredScreen() -> NSScreen? {
        NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main
    }
}
