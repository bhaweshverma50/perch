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

    /// How far the collapsed shape peeks below the hardware notch. The physical notch
    /// occludes everything inside its own bounds, so without this lip nothing collapsed
    /// would ever be visible (pomodoro glow, drop highlight).
    static let lip: CGFloat = 6
    static let expandedSize = CGSize(width: 500, height: 230)

    /// Collapsed window rect: hugs the notch, top-anchored, centered.
    var collapsedRect: CGRect {
        let h = notchHeight + Self.lip
        return CGRect(x: screen.midX - notchWidth / 2,
                      y: screen.maxY - h,
                      width: notchWidth,
                      height: h)
    }

    /// Expanded window rect: top-anchored, centered over the notch.
    var expandedRect: CGRect {
        let s = Self.expandedSize
        return CGRect(x: screen.midX - s.width / 2,
                      y: screen.maxY - s.height,
                      width: s.width,
                      height: s.height)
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
